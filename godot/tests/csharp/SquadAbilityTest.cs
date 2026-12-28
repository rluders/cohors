namespace Cohors.Tests;

using System.Collections.Generic;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Formation;
using Cohors.Gameplay;
using Cohors.Movement;
using static GdUnit4.Assertions;

/// <summary>M6-06: abilities (C-19) over damage (C-16). Squad membership is covered by SquadRegistryTest (M9-01).</summary>
[TestSuite]
[RequireGodotRuntime]
public class SquadAbilityTest
{
	// #528: keep the C# scripts loaded so the finalizer never tears one down while a test registers it.
	[Before]
	public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();

	private static readonly EntityId A = new(1, 1);
	private static readonly EntityId B = new(2, 1);
	private static readonly EntityId C = new(3, 1);
	private static readonly EntityId Enemy = new(9, 1);
	private static readonly EntityId Friend = new(8, 1);

	private sealed class Targets : ITargetSource
	{
		public readonly Dictionary<EntityId, TargetState> States = new();
		public bool TryGetTarget(EntityId id, out TargetState state) => States.TryGetValue(id, out state);
	}

	private static (Ability Ability, DamageSystem Damage, Targets Targets) MakeAbility(float cooldown = 2f, float range = 10f,
		AbilityTargetRule rule = AbilityTargetRule.Hostile)
	{
		var def = new AbilityDefinition { Id = "bolt", CooldownSeconds = cooldown, Range = range, TargetRule = rule, Amount = 3 };
		var damage = new DamageSystem();
		damage.Register(Enemy, 10);
		damage.Register(Friend, 10);
		var targets = new Targets();
		targets.States[Enemy] = new TargetState(new Vec2(3, 4), 0, 1, true);
		targets.States[Friend] = new TargetState(new Vec2(1, 1), 0, 0, true);
		return (new Ability(def, new DamageBoltEffect()), damage, targets);
	}

	private static AttackerState Caster => new(new Vec2(0, 0), 0f, 0);

	[TestCase]
	public void AbilityFiresOncePerCooldownAndAppliesDamage()
	{
		var (ability, damage, targets) = MakeAbility();
		AssertThat(ability.TryUse(A, Caster, Enemy, targets, damage)).IsEqual(AbilityFailure.None);
		AssertThat(ability.TryUse(A, Caster, Enemy, targets, damage)).IsEqual(AbilityFailure.OnCooldown);
		damage.TryGetModel(Enemy, out var model);
		AssertThat(model.CurrentHealth).IsEqual(7);
		AssertThat(damage.AppliedEvents.Count).IsEqual(1);
		ability.Tick(1f);
		AssertThat(ability.TryUse(A, Caster, Enemy, targets, damage)).IsEqual(AbilityFailure.OnCooldown);
		ability.Tick(1f);
		AssertThat(ability.TryUse(A, Caster, Enemy, targets, damage)).IsEqual(AbilityFailure.None);
		AssertThat(model.CurrentHealth).IsEqual(4);
		AssertThat(ability.UsedEvents.Count).IsEqual(2);
	}

	[TestCase]
	public void InvalidTargetsAreRefusedWithoutCooldownOrEffect()
	{
		var (ability, damage, targets) = MakeAbility();
		AssertThat(ability.TryUse(A, Caster, Friend, targets, damage)).IsEqual(AbilityFailure.InvalidTarget);
		AssertThat(ability.TryUse(A, Caster, new EntityId(77, 1), targets, damage)).IsEqual(AbilityFailure.TargetMissing);
		targets.States[Enemy] = new TargetState(new Vec2(3, 4), 0, 1, false);
		AssertThat(ability.TryUse(A, Caster, Enemy, targets, damage)).IsEqual(AbilityFailure.TargetDead);
		targets.States[Enemy] = new TargetState(new Vec2(30, 40), 0, 1, true);
		AssertThat(ability.TryUse(A, Caster, Enemy, targets, damage)).IsEqual(AbilityFailure.OutOfRange);
		AssertThat(ability.CooldownRemaining).IsEqual(0f);
		AssertThat(damage.AppliedEvents.Count).IsEqual(0);
		AssertThat(ability.FailedEvents[0].Reason).IsEqual("invalid_target");
	}

	[TestCase]
	public void RangeBoundaryIsInclusive()
	{
		var (ability, damage, targets) = MakeAbility(range: 5f);
		AssertThat(ability.TryUse(A, Caster, Enemy, targets, damage)).IsEqual(AbilityFailure.None);
	}
}
