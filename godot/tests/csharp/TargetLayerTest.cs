namespace Cohors.Tests;

using System.Collections.Generic;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Gameplay;
using Cohors.Movement;
using static GdUnit4.Assertions;

/// <summary>#338: target-layer masks for attacks and abilities (ground, water, air, structure, game layers).</summary>
[TestSuite]
[RequireGodotRuntime]
public class TargetLayerTest
{
	// #528: keep the C# scripts loaded so the finalizer never tears one down while a test registers it.
	[Before]
	public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();

	private static readonly EntityId Attacker = new(1, 1);
	private static readonly EntityId Victim = new(2, 1);

	private sealed class Targets : ITargetSource
	{
		public readonly Dictionary<EntityId, TargetState> States = new();
		public bool TryGetTarget(EntityId id, out TargetState state) => States.TryGetValue(id, out state);
	}

	private sealed class CountingEffect : IAbilityEffect
	{
		public int Runs;
		public void Apply(in AbilityContext context) => Runs++;
	}

	private sealed class Handler : IAbilityHandler
	{
		public int Runs;
		public AbilityHandlerResult Execute(in AbilityExecution execution)
		{
			Runs++;
			return AbilityHandlerResult.Ok();
		}
	}

	private Targets _targets = null!;
	private DamageSystem _damage = null!;
	private AttackSystem _attacks = null!;

	private static readonly AttackerState Origin = new(new Vec2(0, 0), 0f, 0);

	private void World(TargetLayer layer, float x = 3f, float y = 4f)
	{
		_targets = new Targets();
		_targets.States[Victim] = new TargetState(new Vec2(x, y), 0f, 1, true, Layer: layer);
		_damage = new DamageSystem();
		_damage.Register(Victim, 10);
		_attacks = new AttackSystem(_damage, _targets);
	}

	private static AttackModel Weapon(TargetLayerMask layers, float range = 10f) =>
		new(new AttackProfile(range, 4, 1f, TargetLayers: layers));

	private int Health()
	{
		_damage.TryGetModel(Victim, out var model);
		return model.CurrentHealth;
	}

	[TestCase]
	public void DefaultMaskAndDefaultLayerKeepCurrentContentWorking()
	{
		AssertThat(new AttackProfile(5f, 1, 1f).TargetLayers).IsEqual(TargetLayerMask.All);
		AssertThat(new TargetState(new Vec2(0, 0), 0f, 1, true).Layer).IsEqual(TargetLayer.Ground);
		AssertThat(new AbilitySpec { Id = "a" }.TargetLayers).IsEqual(TargetLayerMask.All);
		AssertThat(TargetLayer.MaskFromGodot(new AbilityDefinition().TargetLayers)).IsEqual(TargetLayerMask.All);
		foreach (var layer in new[] { TargetLayer.Ground, TargetLayer.Water, TargetLayer.Air, TargetLayer.Structure, new TargetLayer(TargetLayer.FirstGameLayer) })
		{
			World(layer);
			AssertThat(_attacks.TryAttack(Attacker, Origin, new AttackModel(new AttackProfile(10f, 4, 1f)), AttackTarget.ForEntity(Victim)))
				.IsEqual(AttackFailure.None);
		}
	}

	[TestCase]
	public void StableIdsAndMaskBits()
	{
		AssertThat(TargetLayer.Ground.Id).IsEqual((byte)0);
		AssertThat(TargetLayer.Water.Id).IsEqual((byte)1);
		AssertThat(TargetLayer.Air.Id).IsEqual((byte)2);
		AssertThat(TargetLayer.Structure.Id).IsEqual((byte)3);
		AssertThat(TargetLayer.Air.Mask).IsEqual(TargetLayerMask.Air);
		AssertThat(TargetLayer.Structure.Mask).IsEqual(TargetLayerMask.Structure);
		AssertThat(new TargetLayer(31).Mask).IsEqual((TargetLayerMask)(1u << 31));
		AssertThat(new TargetLayer(32).IsIn(TargetLayerMask.All)).IsFalse();
		AssertThat(TargetLayer.FromGodot(-1).IsIn(TargetLayerMask.All)).IsFalse();
		AssertThat(TargetLayer.MaskFromGodot(-1)).IsEqual(TargetLayerMask.All);
		AssertThat(TargetLayer.MaskFromGodot(0xFFFFFFFFL)).IsEqual(TargetLayerMask.All);
		AssertThat(TargetLayer.MaskFromGodot(4)).IsEqual(TargetLayerMask.Air);
	}

	[TestCase]
	public void GroundWeaponCannotEngageAirAndNothingIsSpent()
	{
		World(TargetLayer.Air);
		var rifle = Weapon(TargetLayerMask.Ground | TargetLayerMask.Water);
		AssertThat(_attacks.TryAttack(Attacker, Origin, rifle, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.TargetLayer);
		AssertThat(Health()).IsEqual(10);
		AssertThat(rifle.CooldownRemaining).IsEqual(0f);
		AssertThat(_attacks.StartedEvents.Count).IsEqual(0);
		AssertThat(_attacks.FailedEvents[0]).IsEqual(new AttackFailed(Attacker, Victim, AttackFailure.TargetLayer, "target_layer"));
	}

	[TestCase]
	public void AirTargetFilterOnlyAirWeaponsEngageAircraft()
	{
		World(TargetLayer.Air);
		AssertThat(_attacks.TryAttack(Attacker, Origin, Weapon(TargetLayerMask.Air), AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
		AssertThat(Health()).IsEqual(6);
		World(TargetLayer.Ground);
		AssertThat(_attacks.TryAttack(Attacker, Origin, Weapon(TargetLayerMask.Air), AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.TargetLayer);
	}

	[TestCase]
	public void CrossDomainTargetingFollowsTheMask()
	{
		// A ship gun that hits water and ground (shore), but not air or structures.
		var gun = TargetLayerMask.Water | TargetLayerMask.Ground;
		var expected = new Dictionary<TargetLayer, AttackFailure>
		{
			[TargetLayer.Ground] = AttackFailure.None,
			[TargetLayer.Water] = AttackFailure.None,
			[TargetLayer.Air] = AttackFailure.TargetLayer,
			[TargetLayer.Structure] = AttackFailure.TargetLayer,
		};
		foreach (var (layer, failure) in expected)
		{
			World(layer);
			AssertThat(_attacks.TryAttack(Attacker, Origin, Weapon(gun), AttackTarget.ForEntity(Victim))).IsEqual(failure);
		}
	}

	[TestCase]
	public void LayerIsCheckedBeforeRangeHeightAndCooldown()
	{
		World(TargetLayer.Air, x: 300f, y: 400f);
		var weapon = new AttackModel(new AttackProfile(1f, 4, 1f, MaxHeightDifference: 0f, TargetLayers: TargetLayerMask.Ground));
		weapon.Start();
		_targets.States[Victim] = _targets.States[Victim] with { Height = 50f };
		AssertThat(_attacks.TryAttack(Attacker, Origin, weapon, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.TargetLayer);
		// Dead and friendly still come first.
		_targets.States[Victim] = _targets.States[Victim] with { Team = 0 };
		AssertThat(_attacks.TryAttack(Attacker, Origin, weapon, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.TargetFriendly);
	}

	[TestCase]
	public void GameLayersUseBitsFromEight()
	{
		var submerged = new TargetLayer(TargetLayer.FirstGameLayer);
		World(submerged);
		var torpedo = (TargetLayerMask)(1u << TargetLayer.FirstGameLayer);
		AssertThat(_attacks.TryAttack(Attacker, Origin, Weapon(TargetLayerMask.Water), AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.TargetLayer);
		AssertThat(_attacks.TryAttack(Attacker, Origin, Weapon(torpedo), AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
	}

	[TestCase]
	public void PointTargetsHaveNoLayer()
	{
		var profile = new AttackProfile(10f, 4, 1f, TargetLayers: TargetLayerMask.None);
		var point = new TargetState(new Vec2(3, 4), 0f, -1, true, false, TargetLayer.Air);
		AssertThat(AttackRules.Check(Origin, profile, point, 0f)).IsEqual(AttackFailure.None);
	}

	[TestCase]
	public void AbilityRefusesATargetOutsideItsLayers()
	{
		World(TargetLayer.Air);
		var effect = new CountingEffect();
		var def = new AbilityDefinition { Id = "net", CooldownSeconds = 2f, Range = 1f, TargetLayers = (long)TargetLayerMask.Ground };
		var ability = new Ability(def, effect);
		// Out of range too: the layer is reported first.
		AssertThat(ability.TryUse(Attacker, Origin, Victim, _targets, _damage)).IsEqual(AbilityFailure.TargetLayer);
		AssertThat(ability.FailedEvents[0].Reason).IsEqual("target_layer");
		AssertThat(ability.CooldownRemaining).IsEqual(0f);
		AssertThat(effect.Runs).IsEqual(0);
		def.TargetLayers = (long)TargetLayerMask.Air;
		def.Range = 10f;
		AssertThat(ability.TryUse(Attacker, Origin, Victim, _targets, _damage)).IsEqual(AbilityFailure.None);
		AssertThat(effect.Runs).IsEqual(1);
	}

	[TestCase]
	public void AbilityRuntimeRefusesATargetOutsideItsLayers()
	{
		World(TargetLayer.Structure);
		_targets.States[Attacker] = new TargetState(new Vec2(0, 0), 0f, 0, true);
		var runtime = new AbilityRuntime(_targets);
		var handler = new Handler();
		runtime.Register(new AbilitySpec { Id = "snipe", Range = 1f, TargetLayers = TargetLayerMask.Ground | TargetLayerMask.Air }, handler);
		runtime.Register(new AbilitySpec { Id = "demolish", Range = 10f, TargetLayers = TargetLayerMask.Structure }, handler);
		var snipe = runtime.Grant(Attacker, "snipe");
		var demolish = runtime.Grant(Attacker, "demolish");
		runtime.Submit(Attacker, snipe, AbilityTarget.ForEntity(Victim));
		runtime.Submit(Attacker, demolish, AbilityTarget.ForEntity(Victim));
		runtime.Tick(1);
		AssertThat(runtime.Results[0].Outcome).IsEqual(AbilityOutcome.TargetLayer);
		AssertThat(runtime.Results[0].Reason).IsEqual("target_layer");
		AssertThat(runtime.Results[1].Outcome).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(handler.Runs).IsEqual(1);
		AssertThat(AbilitySpec.FromDefinition(new AbilityDefinition { Id = "x", TargetLayers = (long)TargetLayerMask.Air }, 20).TargetLayers)
			.IsEqual(TargetLayerMask.Air);
	}
}
