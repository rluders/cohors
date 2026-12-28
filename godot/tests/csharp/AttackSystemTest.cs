namespace Cohors.Tests;

using System.Collections.Generic;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Movement;
using static GdUnit4.Assertions;

/// <summary>M6-02: attack, targeting and range rules (C-16) over the damage model, with E-03/E-04 events.</summary>
[TestSuite]
[RequireGodotRuntime]
public class AttackSystemTest
{
	// #528: keep the C# scripts loaded so the finalizer never tears one down while a test registers it.
	[Before]
	public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();

	private static readonly EntityId Attacker = new(1, 1);
	private static readonly EntityId Victim = new(2, 1);
	private static readonly EntityId Ally = new(3, 1);

	private sealed class Targets : ITargetSource
	{
		public readonly Dictionary<EntityId, TargetState> States = new();
		public bool TryGetTarget(EntityId id, out TargetState state) => States.TryGetValue(id, out state);
	}

	private readonly Targets _targets = new();
	private readonly DamageSystem _damage = new();
	private AttackSystem _attacks = null!;

	private static AttackerState At(float x, float y, int team = 0, float height = 0f) => new(new Vec2(x, y), height, team);

	private AttackModel Setup(float range = 5f, int damage = 4, float cooldown = 1f, float maxHeight = float.PositiveInfinity,
		float victimX = 3f, float victimY = 4f, int victimTeam = 1, int victimHealth = 10)
	{
		_targets.States.Clear();
		_targets.States[Victim] = new TargetState(new Vec2(victimX, victimY), 0f, victimTeam, true);
		_targets.States[Ally] = new TargetState(new Vec2(1f, 1f), 0f, 0, true);
		_damage.Register(Victim, victimHealth);
		_damage.Register(Ally, victimHealth);
		_attacks = new AttackSystem(_damage, _targets);
		return new AttackModel(new AttackProfile(range, damage, cooldown, maxHeight));
	}

	[TestCase]
	public void InRangeAttackAppliesDamageOnceAndEmitsEvents()
	{
		var model = Setup(range: 10f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
		_damage.TryGetModel(Victim, out var health);
		AssertThat(health.CurrentHealth).IsEqual(6);
		AssertThat(_attacks.StartedEvents.Count).IsEqual(1);
		AssertThat(_attacks.CompletedEvents[0]).IsEqual(new AttackCompleted(Attacker, Victim, 4, false));
		AssertThat(_damage.AppliedEvents.Count).IsEqual(1);
		AssertThat(_damage.AppliedEvents[0].Source).IsEqual(Attacker);
	}

	[TestCase]
	public void RangeBoundaryIsInclusive()
	{
		// (3,4) is exactly 5 away: the old owner.distance_squared_to(Vector2) call never got this far.
		var model = Setup(range: 5f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
		var barely = Setup(range: 4.999f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), barely, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.OutOfRange);
	}

	[TestCase]
	public void OutOfRangeAppliesNothingAndReportsReason()
	{
		var model = Setup(range: 2f);
		var failure = _attacks.TryAttack(Attacker, At(0, 0), model, AttackTarget.ForEntity(Victim));
		AssertThat(failure).IsEqual(AttackFailure.OutOfRange);
		_damage.TryGetModel(Victim, out var health);
		AssertThat(health.CurrentHealth).IsEqual(10);
		AssertThat(_attacks.FailedEvents[0].Reason).IsEqual("out_of_range");
		AssertThat(_attacks.CompletedEvents.Count).IsEqual(0);
		AssertThat(model.CooldownRemaining).IsEqual(0f);
	}

	[TestCase]
	public void FriendlyTargetIsRejected()
	{
		var model = Setup(range: 10f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, AttackTarget.ForEntity(Ally))).IsEqual(AttackFailure.TargetFriendly);
		AssertThat(_attacks.FailedEvents[0].Reason).IsEqual("target_friendly");
		_damage.TryGetModel(Ally, out var health);
		AssertThat(health.CurrentHealth).IsEqual(10);
	}

	[TestCase]
	public void DeadAndMissingTargetsAreRejected()
	{
		var model = Setup(range: 10f, damage: 100);
		var target = AttackTarget.ForEntity(Victim);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.None); // kills it
		model.Tick(10f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.TargetDead);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, AttackTarget.ForEntity(new EntityId(9, 1)))).IsEqual(AttackFailure.TargetMissing);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, new AttackTarget())).IsEqual(AttackFailure.NoTarget);
		AssertThat(_attacks.FailedEvents.Count).IsEqual(3);
		AssertThat(_damage.DestroyedEvents.Count).IsEqual(1);
	}

	[TestCase]
	public void CooldownAllowsOneAttackPerPeriod()
	{
		var model = Setup(range: 10f, damage: 2, cooldown: 1f);
		var target = AttackTarget.ForEntity(Victim);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.None);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.OnCooldown);
		model.Tick(0.5f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.OnCooldown);
		model.Tick(0.5f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.None);
		_damage.TryGetModel(Victim, out var health);
		AssertThat(health.CurrentHealth).IsEqual(6);
	}

	// ---- #385: a running cooldown survives a change of values ---------------------------------

	[TestCase]
	public void ChangingDamageOrRangeKeepsTheRunningCooldown()
	{
		var model = Setup(range: 5f, damage: 2, cooldown: 1f);
		var target = AttackTarget.ForEntity(Victim);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.None);
		model.Tick(0.25f);
		model.Profile = model.Profile with { Damage = 3, Range = 8f };
		AssertThat(model.CooldownRemaining).IsEqual(0.75f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.OnCooldown);
		model.Tick(0.75f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.None);
		_damage.TryGetModel(Victim, out var health);
		AssertThat(health.CurrentHealth).IsEqual(5); // 10 - 2 - 3
	}

	[TestCase]
	public void ChangingTheCooldownScalesTheRemainingTime()
	{
		var model = Setup(range: 10f, cooldown: 2f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
		model.Tick(0.5f); // a quarter waited, 1.5 s of 2 s left
		model.Profile = model.Profile with { CooldownSeconds = 1f };
		AssertThat(model.CooldownRemaining).IsEqual(0.75f); // still a quarter waited
		AssertThat(model.CooldownDuration).IsEqual(1f);
		model.Profile = model.Profile with { CooldownSeconds = 4f };
		AssertThat(model.CooldownRemaining).IsEqual(3f);
		model.Tick(3f);
		AssertThat(model.CooldownRemaining).IsEqual(0f);
	}

	[TestCase]
	public void ACooldownOfZeroMakesTheAttackerReadyAndAChangeWhileReadyStaysReady()
	{
		var model = Setup(range: 10f, cooldown: 1f);
		model.Profile = model.Profile with { CooldownSeconds = 3f, Damage = 7 };
		AssertThat(model.CooldownRemaining).IsEqual(0f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
		AssertThat(model.CooldownRemaining).IsEqual(3f);
		model.Profile = model.Profile with { CooldownSeconds = 0f };
		AssertThat(model.CooldownRemaining).IsEqual(0f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
		AssertThat(model.CooldownRemaining).IsEqual(0f);
		model.Profile = model.Profile with { CooldownSeconds = 2f }; // from 0: nothing is running
		AssertThat(model.CooldownRemaining).IsEqual(0f);
	}

	[TestCase]
	public void ResetCooldownEndsTheRunningCooldown()
	{
		var model = Setup(range: 10f, cooldown: 5f);
		var target = AttackTarget.ForEntity(Victim);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.None);
		model.ResetCooldown();
		AssertThat(model.CooldownRemaining).IsEqual(0f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, target)).IsEqual(AttackFailure.None);
		AssertThat(model.CooldownRemaining).IsEqual(5f);
	}

	[TestCase]
	public void BridgeConfigureKeepsTheRunningCooldown()
	{
		var bridge = new AttackBridge();
		bridge.configure(5f, 4, 2f, -1f, -1, false);
		bridge.start();
		bridge.tick(1f);
		bridge.configure(5f, 9, 2f, -1f, -1, false); // a damage buff between two shots
		AssertThat(bridge.get_cooldown_remaining()).IsEqual(1f);
		AssertThat(bridge.get_damage()).IsEqual(9);
		bridge.configure(5f, 9, 1f, -1f, -1, false);
		AssertThat(bridge.get_cooldown_remaining()).IsEqual(0.5f);
		bridge.reset_cooldown();
		AssertThat(bridge.get_cooldown_remaining()).IsEqual(0f);
	}

	[TestCase]
	public void ProfileChangesDuringACooldownReplayIdentically()
	{
		float[] Run()
		{
			var model = new AttackModel(new AttackProfile(5f, 1, 1.3f));
			var trace = new List<float>();
			model.Start();
			for (int i = 0; i < 40; i++)
			{
				if (i % 7 == 3)
				{
					model.Profile = model.Profile with { CooldownSeconds = 0.7f + (i % 5) * 0.37f, Damage = i };
				}
				model.Tick(1f / 30f);
				if (model.CooldownRemaining == 0f)
				{
					model.Start();
				}
				trace.Add(model.CooldownRemaining);
			}
			return trace.ToArray();
		}
		AssertThat(Run()).IsEqual(Run());
	}

	[TestCase]
	public void SharedTargetSeesTargetMoveAndDie()
	{
		var model = Setup(range: 5f, damage: 100, cooldown: 0f);
		var other = new AttackModel(model.Profile);
		var shared = AttackTarget.ForEntity(Victim);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, shared)).IsEqual(AttackFailure.None);
		Setup(range: 5f, damage: 100, cooldown: 0f);
		_targets.States[Victim] = new TargetState(new Vec2(30f, 0f), 0f, 1, true); // the target moved away
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), other, shared)).IsEqual(AttackFailure.OutOfRange);
		_targets.States[Victim] = new TargetState(new Vec2(1f, 0f), 0f, 1, true); // and back
		AssertThat(_attacks.TryAttack(new EntityId(4, 1), At(0, 0), other, shared)).IsEqual(AttackFailure.None);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, shared)).IsEqual(AttackFailure.TargetDead); // dead for every holder
	}

	[TestCase]
	public void HeightRuleOnlyAppliesWhenConfigured()
	{
		var flat = Setup(range: 10f);
		_targets.States[Victim] = new TargetState(new Vec2(1f, 0f), 50f, 1, true);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), flat, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
		var limited = new AttackModel(new AttackProfile(10f, 1, 0f, 2f));
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), limited, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.HeightOutOfRange);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0, height: 49f), limited, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
	}

	[TestCase]
	public void PointTargetIsRangeCheckedOnly()
	{
		var point = AttackTarget.ForPoint(new Vec2(3f, 4f));
		var state = AttackRules.Check(At(0, 0), new AttackProfile(5f, 1, 0f), ResolvedPoint(point), 0f);
		AssertThat(state).IsEqual(AttackFailure.None);
		var model = Setup(range: 10f);
		AssertThat(_attacks.TryAttack(Attacker, At(0, 0), model, point)).IsEqual(AttackFailure.TargetMissing); // nothing to damage
	}

	private TargetState ResolvedPoint(AttackTarget point)
	{
		point.Resolve(_targets, out var state);
		return state;
	}
}
