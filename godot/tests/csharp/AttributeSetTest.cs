namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using Cohors.Attributes;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Movement;
using static GdUnit4.Assertions;

/// <summary>M10-01: attribute definitions, modifier evaluation order, removal, batches and the combat consumer.</summary>
[TestSuite]
[RequireGodotRuntime]
public class AttributeSetTest
{
	// #528: keep the C# scripts loaded so the finalizer never tears one down while a test registers it.
	[Before]
	public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();

	private static readonly AttributeId Health = new(0);
	private static readonly AttributeId Damage = new(1);
	private static readonly AttributeId Range = new(2);
	private static readonly AttributeId Cooldown = new(3);
	private static readonly EntityId A = new(1, 1);
	private static readonly EntityId B = new(2, 1);
	private static readonly EntityId C = new(3, 1);
	private static readonly ModifierSource Upgrade = ModifierSource.FromOwner(7);
	private static readonly ModifierSource Aura = ModifierSource.FromOwner(9);

	private static AttributeRegistry Registry()
	{
		var defs = new List<AttributeDefinition>
		{
			new(Health, "health", "hp", 100f, 0f, 1000f),
			new(Damage, "damage", "hp", 10f, 0f, 500f),
			new(Range, "range", "px", 5f, 0f, 100f),
			new(Cooldown, "cooldown", "seconds", 1f, 0f, 60f),
		};
		AssertThat(AttributeRegistry.TryCreate(defs, out var registry, out _)).IsEqual(AttributeError.None);
		return registry!;
	}

	private static float Get(AttributeSet set, EntityId e, AttributeId a)
	{
		AssertThat(set.Evaluate(e, a, out var v)).IsTrue();
		return v;
	}

	private static ModifierId Add(AttributeSet set, EntityId target, AttributeId attr, ModifierOp op, float value,
		ModifierSource? source = null, int priority = 0, long expires = ModifierSpec.NoExpiry)
	{
		var error = set.AddModifier(new ModifierSpec(target, attr, op, value, source ?? Upgrade, priority, expires), out var id);
		AssertThat(error).IsEqual(AttributeError.None);
		return id;
	}

	// ---- definitions --------------------------------------------------------------------------

	[TestCase]
	public void InvalidDefinitionsAreRejectedWithTheirReason()
	{
		AttributeError Try(params AttributeDefinition[] defs) => AttributeRegistry.TryCreate(defs, out _, out _);
		AssertThat(Try(new AttributeDefinition(new AttributeId(-1), "x", "", 0, 0, 1))).IsEqual(AttributeError.InvalidId);
		AssertThat(Try(new AttributeDefinition(new AttributeId(AttributeRegistry.MaxAttributes), "x", "", 0, 0, 1))).IsEqual(AttributeError.InvalidId);
		AssertThat(Try(new AttributeDefinition(new AttributeId(0), " ", "", 0, 0, 1))).IsEqual(AttributeError.InvalidKey);
		AssertThat(Try(new AttributeDefinition(new AttributeId(0), "x", "", float.NaN, 0, 1))).IsEqual(AttributeError.InvalidRange);
		AssertThat(Try(new AttributeDefinition(new AttributeId(0), "x", "", 0, 0, float.PositiveInfinity))).IsEqual(AttributeError.InvalidRange);
		AssertThat(Try(new AttributeDefinition(new AttributeId(0), "x", "", 0, 5, 1))).IsEqual(AttributeError.InvalidRange);
		AssertThat(Try(new AttributeDefinition(new AttributeId(0), "x", "", 9, 0, 1))).IsEqual(AttributeError.InvalidRange);
		AssertThat(Try(new AttributeDefinition(new AttributeId(0), "x", "", 0, 0, 1), new AttributeDefinition(new AttributeId(0), "y", "", 0, 0, 1)))
			.IsEqual(AttributeError.DuplicateId);
		AssertThat(Try(new AttributeDefinition(new AttributeId(0), "x", "", 0, 0, 1), new AttributeDefinition(new AttributeId(1), "x", "", 0, 0, 1)))
			.IsEqual(AttributeError.InvalidKey);
	}

	[TestCase]
	public void KeysResolveToStableIds()
	{
		var registry = Registry();
		AssertThat(registry.TryGetId("range", out var id)).IsTrue();
		AssertThat(id).IsEqual(Range);
		AssertThat(registry.TryGetId("armor", out _)).IsFalse();
	}

	// ---- evaluation ---------------------------------------------------------------------------

	[TestCase]
	public void NoModifiersGivesDefaultThenExplicitBase()
	{
		var set = new AttributeSet(Registry());
		AssertThat(set.SetBase(A, Health, 50f)).IsEqual(AttributeError.None);
		AssertThat(Get(set, A, Health)).IsEqual(50f);
		AssertThat(Get(set, A, Damage)).IsEqual(10f); // definition default
	}

	[TestCase]
	public void StagesApplyInOrderBaseAddMultiplyOverride()
	{
		var set = new AttributeSet(Registry());
		set.SetBase(A, Damage, 10f);
		Add(set, A, Damage, ModifierOp.Multiply, 2f);
		Add(set, A, Damage, ModifierOp.Add, 5f); // added later but still applied before the multiply
		AssertThat(Get(set, A, Damage)).IsEqual(30f); // (10 + 5) * 2, not 10 * 2 + 5
		Add(set, A, Damage, ModifierOp.Override, 7f);
		AssertThat(Get(set, A, Damage)).IsEqual(7f);
	}

	[TestCase]
	public void AddsAndMultipliersStack()
	{
		var set = new AttributeSet(Registry());
		set.SetBase(A, Damage, 10f);
		Add(set, A, Damage, ModifierOp.Add, 2f);
		Add(set, A, Damage, ModifierOp.Add, 3f);
		Add(set, A, Damage, ModifierOp.Multiply, 1.5f);
		Add(set, A, Damage, ModifierOp.Multiply, 2f);
		AssertThat(Get(set, A, Damage)).IsEqual(45f); // (10 + 5) * 1.5 * 2
	}

	[TestCase]
	public void HighestPriorityOverrideWins()
	{
		var set = new AttributeSet(Registry());
		Add(set, A, Damage, ModifierOp.Override, 1f, Upgrade, priority: 1);
		Add(set, A, Damage, ModifierOp.Override, 2f, Aura, priority: 5);
		Add(set, A, Damage, ModifierOp.Override, 3f, Upgrade, priority: 2);
		AssertThat(Get(set, A, Damage)).IsEqual(2f);
	}

	[TestCase]
	public void EqualPriorityOverridesResolveByLowestSourceRegardlessOfInsertionOrder()
	{
		foreach (var firstAura in new[] { true, false })
		{
			var set = new AttributeSet(Registry());
			if (firstAura)
			{
				Add(set, A, Damage, ModifierOp.Override, 20f, Aura, priority: 3);
				Add(set, A, Damage, ModifierOp.Override, 10f, Upgrade, priority: 3);
			}
			else
			{
				Add(set, A, Damage, ModifierOp.Override, 10f, Upgrade, priority: 3);
				Add(set, A, Damage, ModifierOp.Override, 20f, Aura, priority: 3);
			}
			AssertThat(Get(set, A, Damage)).IsEqual(10f); // owner 7 < owner 9
		}
	}

	[TestCase]
	public void SameSourceAndPriorityFallsBackToLowestModifierId()
	{
		var set = new AttributeSet(Registry());
		Add(set, A, Damage, ModifierOp.Override, 11f, Upgrade, priority: 1);
		Add(set, A, Damage, ModifierOp.Override, 22f, Upgrade, priority: 1);
		AssertThat(Get(set, A, Damage)).IsEqual(11f);
	}

	[TestCase]
	public void EntitySourcesOrderAfterOwnerKeys()
	{
		var set = new AttributeSet(Registry());
		Add(set, A, Damage, ModifierOp.Override, 1f, ModifierSource.FromEntity(B));
		Add(set, A, Damage, ModifierOp.Override, 2f, Aura);
		AssertThat(Get(set, A, Damage)).IsEqual(2f);
	}

	[TestCase]
	public void ResultIsClampedToTheDefinitionRange()
	{
		var set = new AttributeSet(Registry());
		Add(set, A, Damage, ModifierOp.Add, 10000f);
		AssertThat(Get(set, A, Damage)).IsEqual(500f);
		Add(set, B, Damage, ModifierOp.Add, -10000f);
		AssertThat(Get(set, B, Damage)).IsEqual(0f);
	}

	[TestCase]
	public void FloatOverflowClampsToTheBoundAndInfinityMinusInfinityFallsBackToDefault()
	{
		var set = new AttributeSet(Registry());
		Add(set, A, Damage, ModifierOp.Multiply, float.MaxValue);
		Add(set, A, Damage, ModifierOp.Multiply, float.MaxValue); // 10 * MaxValue * MaxValue overflows to +inf
		AssertThat(Get(set, A, Damage)).IsEqual(500f);
		Add(set, B, Damage, ModifierOp.Add, float.MaxValue);
		Add(set, B, Damage, ModifierOp.Add, float.MaxValue);
		Add(set, B, Damage, ModifierOp.Multiply, -float.MaxValue);
		Add(set, B, Damage, ModifierOp.Multiply, 2f); // (+inf) * -MaxValue * 2 = -inf
		AssertThat(Get(set, B, Damage)).IsEqual(0f);
		Add(set, C, Damage, ModifierOp.Add, float.MaxValue);
		Add(set, C, Damage, ModifierOp.Add, float.MaxValue);
		Add(set, C, Damage, ModifierOp.Multiply, 0f); // +inf * 0 = NaN
		AssertThat(Get(set, C, Damage)).IsEqual(10f);
	}

	[TestCase]
	public void RepeatedEvaluationIsStableAndSetsAreDeterministic()
	{
		float Run()
		{
			var set = new AttributeSet(Registry());
			set.SetBase(A, Damage, 0.1f);
			for (var i = 0; i < 50; i++)
			{
				Add(set, A, Damage, ModifierOp.Add, 0.1f * (i + 1));
				Add(set, A, Damage, ModifierOp.Multiply, 1f + 0.003f * i);
			}
			var first = Get(set, A, Damage);
			AssertThat(Get(set, A, Damage)).IsEqual(first);
			set.Recompute();
			AssertThat(Get(set, A, Damage)).IsEqual(first);
			return first;
		}
		AssertThat(BitConverter.SingleToInt32Bits(Run())).IsEqual(BitConverter.SingleToInt32Bits(Run()));
	}

	// ---- invalid input ------------------------------------------------------------------------

	[TestCase]
	public void NonFiniteBasesAndModifiersAreRejectedAndChangeNothing()
	{
		var set = new AttributeSet(Registry());
		var revision = set.Revision;
		AssertThat(set.SetBase(A, Damage, float.NaN)).IsEqual(AttributeError.NonFiniteValue);
		AssertThat(set.SetBase(A, Damage, float.PositiveInfinity)).IsEqual(AttributeError.NonFiniteValue);
		AssertThat(set.AddModifier(new ModifierSpec(A, Damage, ModifierOp.Add, float.NaN, Upgrade), out var id)).IsEqual(AttributeError.NonFiniteValue);
		AssertThat(id.IsValid).IsFalse();
		AssertThat(set.AddModifier(new ModifierSpec(A, Damage, ModifierOp.Multiply, float.NegativeInfinity, Upgrade), out _)).IsEqual(AttributeError.NonFiniteValue);
		AssertThat(set.Revision).IsEqual(revision);
		AssertThat(set.EntityCount).IsEqual(0);
		AssertThat(set.ModifierCount).IsEqual(0);
	}

	[TestCase]
	public void UnknownAttributeInvalidEntitySourceAndOpAreRejected()
	{
		var set = new AttributeSet(Registry());
		AssertThat(set.SetBase(A, new AttributeId(99), 1f)).IsEqual(AttributeError.UnknownAttribute);
		AssertThat(set.SetBase(EntityId.Invalid, Damage, 1f)).IsEqual(AttributeError.InvalidEntity);
		AssertThat(set.AddModifier(new ModifierSpec(A, Damage, ModifierOp.Add, 1f, ModifierSource.FromEntity(EntityId.Invalid)), out _))
			.IsEqual(AttributeError.InvalidSource);
		AssertThat(set.AddModifier(new ModifierSpec(A, Damage, (ModifierOp)9, 1f, Upgrade), out _)).IsEqual(AttributeError.InvalidOp);
		AssertThat(set.ModifierCount).IsEqual(0);
		AssertThat(set.Evaluate(A, Damage, out _)).IsFalse();
	}

	// ---- removal and lifetime -----------------------------------------------------------------

	[TestCase]
	public void RemovalRestoresTheEarlierValueBitForBitAndIsIdempotent()
	{
		var set = new AttributeSet(Registry());
		set.SetBase(A, Damage, 10f);
		var keep = Add(set, A, Damage, ModifierOp.Add, 0.3f);
		var before = Get(set, A, Damage);
		var temp = Add(set, A, Damage, ModifierOp.Multiply, 1.7f);
		AssertThat(Get(set, A, Damage)).IsNotEqual(before);
		AssertThat(set.RemoveModifier(temp)).IsTrue();
		AssertThat(BitConverter.SingleToInt32Bits(Get(set, A, Damage))).IsEqual(BitConverter.SingleToInt32Bits(before));
		var revision = set.Revision;
		AssertThat(set.RemoveModifier(temp)).IsFalse();
		AssertThat(set.RemoveModifier(new ModifierId(9999))).IsFalse();
		AssertThat(set.Revision).IsEqual(revision);
		AssertThat(set.HasModifier(keep)).IsTrue();
	}

	[TestCase]
	public void RemoveBySourceTakesEveryModifierOfThatSourceOnly()
	{
		var set = new AttributeSet(Registry());
		Add(set, A, Damage, ModifierOp.Add, 1f, Upgrade);
		Add(set, B, Range, ModifierOp.Add, 1f, Upgrade);
		var other = Add(set, A, Damage, ModifierOp.Add, 2f, Aura);
		AssertThat(set.RemoveBySource(Upgrade)).IsEqual(2);
		AssertThat(set.ModifierCount).IsEqual(1);
		AssertThat(set.HasModifier(other)).IsTrue();
		AssertThat(Get(set, A, Damage)).IsEqual(12f);
		AssertThat(set.RemoveBySource(Upgrade)).IsEqual(0);
	}

	[TestCase]
	public void ExpiryRemovesAtItsTickAndNotBefore()
	{
		var set = new AttributeSet(Registry());
		var timed = Add(set, A, Damage, ModifierOp.Add, 5f, expires: 10);
		var forever = Add(set, A, Damage, ModifierOp.Add, 1f);
		AssertThat(set.ExpireDue(9)).IsEqual(0);
		AssertThat(Get(set, A, Damage)).IsEqual(16f);
		AssertThat(set.ExpireDue(10)).IsEqual(1);
		AssertThat(set.HasModifier(timed)).IsFalse();
		AssertThat(set.HasModifier(forever)).IsTrue();
		AssertThat(Get(set, A, Damage)).IsEqual(11f);
		AssertThat(set.ExpireDue(1000)).IsEqual(0);
	}

	[TestCase]
	public void RemovedEntityLeavesNoModifiersAndAStaleGenerationDoesNotAlias()
	{
		var set = new AttributeSet(Registry());
		var m1 = Add(set, A, Damage, ModifierOp.Add, 5f);
		var m2 = Add(set, A, Range, ModifierOp.Add, 5f);
		Add(set, B, Damage, ModifierOp.Add, 1f);
		AssertThat(set.RemoveEntity(A)).IsEqual(2);
		AssertThat(set.HasEntity(A)).IsFalse();
		AssertThat(set.HasModifier(m1)).IsFalse();
		AssertThat(set.HasModifier(m2)).IsFalse();
		AssertThat(set.ModifierCount).IsEqual(1);
		AssertThat(set.RemoveEntity(A)).IsEqual(0);
		var reused = new EntityId(A.Index, A.Generation + 1);
		AssertThat(set.Evaluate(reused, Damage, out _)).IsFalse();
	}

	[TestCase]
	public void PruneStaleDropsDeadTargetsAndDeadEntitySourcesButKeepsOwnerKeys()
	{
		var set = new AttributeSet(Registry());
		Add(set, A, Damage, ModifierOp.Add, 1f, ModifierSource.FromEntity(B)); // source B will die
		Add(set, A, Range, ModifierOp.Add, 1f, Upgrade);                        // owner key stays
		Add(set, C, Damage, ModifierOp.Add, 1f, ModifierSource.FromEntity(A));  // target C will die
		var alive = new HashSet<EntityId> { A };
		AssertThat(set.PruneStale(alive.Contains)).IsEqual(2);
		AssertThat(set.HasEntity(C)).IsFalse();
		AssertThat(set.ModifierCount).IsEqual(1);
		AssertThat(Get(set, A, Damage)).IsEqual(10f);
		AssertThat(Get(set, A, Range)).IsEqual(6f);
		AssertThat(set.PruneStale(alive.Contains)).IsEqual(0);
	}

	// ---- revisions, cache, batches ------------------------------------------------------------

	[TestCase]
	public void ReadsNeverMutateAndRecomputeIsTheOnlyCacheWriter()
	{
		var set = new AttributeSet(Registry());
		Add(set, A, Damage, ModifierOp.Add, 5f);
		var revision = set.Revision;
		AssertThat(set.DirtyCount).IsEqual(1);
		AssertThat(Get(set, A, Damage)).IsEqual(15f);
		Span<float> output = stackalloc float[1];
		set.EvaluateBatch(new[] { A }, new[] { Damage }, output);
		AssertThat(set.DirtyCount).IsEqual(1); // reading a dirty entity did not refresh the cache
		AssertThat(set.Revision).IsEqual(revision);
		AssertThat(set.Recompute()).IsEqual(1);
		AssertThat(set.DirtyCount).IsEqual(0);
		AssertThat(set.Recompute()).IsEqual(0);
		AssertThat(Get(set, A, Damage)).IsEqual(15f);
		Add(set, A, Damage, ModifierOp.Add, 1f);
		AssertThat(set.DirtyCount).IsEqual(1);
		AssertThat(Get(set, A, Damage)).IsEqual(16f); // a stale cache is never served
	}

	[TestCase]
	public void EveryMutationBumpsTheRevisionOncePerCall()
	{
		var set = new AttributeSet(Registry());
		var r0 = set.Revision;
		set.SetBase(A, Health, 1f);
		AssertThat(set.Revision).IsEqual(r0 + 1);
		var specs = new[]
		{
			new ModifierSpec(A, Damage, ModifierOp.Add, 1f, Upgrade),
			new ModifierSpec(B, Damage, ModifierOp.Add, 1f, Upgrade),
			new ModifierSpec(C, Damage, ModifierOp.Add, 1f, Upgrade),
		};
		var ids = new ModifierId[3];
		AssertThat(set.AddModifiers(specs, ids, out _)).IsEqual(AttributeError.None);
		AssertThat(set.Revision).IsEqual(r0 + 2);
		AssertThat(set.RemoveModifiers(ids)).IsEqual(3);
		AssertThat(set.Revision).IsEqual(r0 + 3);
	}

	[TestCase]
	public void BatchWriteIsAllOrNothing()
	{
		var set = new AttributeSet(Registry());
		var specs = new[]
		{
			new ModifierSpec(A, Damage, ModifierOp.Add, 1f, Upgrade),
			new ModifierSpec(B, Damage, ModifierOp.Add, float.NaN, Upgrade),
		};
		var ids = new ModifierId[2];
		AssertThat(set.AddModifiers(specs, ids, out var failed)).IsEqual(AttributeError.NonFiniteValue);
		AssertThat(failed).IsEqual(1);
		AssertThat(set.ModifierCount).IsEqual(0);
		AssertThat(set.EntityCount).IsEqual(0);
		AssertThat(set.SetBaseBatch(new[] { A, B }, Damage, new[] { 1f, float.NaN }, out failed)).IsEqual(AttributeError.NonFiniteValue);
		AssertThat(failed).IsEqual(1);
		AssertThat(set.HasEntity(A)).IsFalse();
	}

	[TestCase]
	public void BatchReadReturnsOneRevisionRowMajorValuesAndNaNForMissing()
	{
		var set = new AttributeSet(Registry());
		set.SetBaseBatch(new[] { A, B }, Damage, new[] { 1f, 2f }, out _);
		Add(set, B, Range, ModifierOp.Add, 1f);
		var output = new float[6];
		var result = set.EvaluateBatch(new[] { A, B, C }, new[] { Damage, Range }, output);
		AssertThat(result.Revision).IsEqual(set.Revision);
		AssertThat(result.Missing).IsEqual(1);
		AssertThat(output[0]).IsEqual(1f);
		AssertThat(output[1]).IsEqual(5f);
		AssertThat(output[2]).IsEqual(2f);
		AssertThat(output[3]).IsEqual(6f);
		AssertThat(float.IsNaN(output[4]) && float.IsNaN(output[5])).IsTrue();
		AssertThat(set.EvaluateBatch(new[] { A }, new[] { new AttributeId(77) }, output).Error).IsEqual(AttributeError.UnknownAttribute);
	}

	[TestCase]
	public void ModifierIdsAreNeverReused()
	{
		var set = new AttributeSet(Registry());
		var first = Add(set, A, Damage, ModifierOp.Add, 1f);
		set.RemoveModifier(first);
		var second = Add(set, A, Damage, ModifierOp.Add, 1f);
		AssertThat(second.Value).IsGreater(first.Value);
	}

	// ---- combat consumer ----------------------------------------------------------------------

	private sealed class Targets : ITargetSource
	{
		public readonly Dictionary<EntityId, TargetState> States = new();
		public bool TryGetTarget(EntityId id, out TargetState state) => States.TryGetValue(id, out state);
	}

	[TestCase]
	public void AttackSystemUsesEvaluatedDamageRangeAndCooldown()
	{
		var set = new AttributeSet(Registry());
		var attributes = new AttackAttributes(Damage, Range, Cooldown);
		var profile = new AttackProfile(5f, 4, 1f);
		attributes.Seed(set, A, profile);
		var targets = new Targets();
		targets.States[B] = new TargetState(new Vec2(8f, 0f), 0f, 1, true);
		var damage = new DamageSystem();
		damage.Register(B, 100);
		var attacks = new AttackSystem(damage, targets, set, attributes);
		var model = new AttackModel(profile);
		var attacker = new AttackerState(new Vec2(0f, 0f), 0f, 0);

		AssertThat(attacks.TryAttack(A, attacker, model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.OutOfRange); // range 5 < 8

		Add(set, A, Range, ModifierOp.Add, 5f);       // 10: now in range
		Add(set, A, Damage, ModifierOp.Multiply, 2.5f); // 4 * 2.5 = 10
		Add(set, A, Cooldown, ModifierOp.Multiply, 0.5f);
		AssertThat(attacks.TryAttack(A, attacker, model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.None);
		damage.TryGetModel(B, out var health);
		AssertThat(health.CurrentHealth).IsEqual(90);
		AssertThat(model.CooldownRemaining).IsEqual(0.5f);
	}

	[TestCase]
	public void AttackSystemWithoutAttributesOrWithUnknownAttackerKeepsTheStaticProfile()
	{
		var set = new AttributeSet(Registry());
		var attributes = new AttackAttributes(Damage, Range, Cooldown);
		var targets = new Targets();
		targets.States[B] = new TargetState(new Vec2(3f, 0f), 0f, 1, true);
		var damage = new DamageSystem();
		damage.Register(B, 100);
		var attacks = new AttackSystem(damage, targets, set, attributes);
		var model = new AttackModel(new AttackProfile(5f, 4, 2f));
		AssertThat(attacks.TryAttack(A, new AttackerState(new Vec2(0f, 0f), 0f, 0), model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.None);
		damage.TryGetModel(B, out var health);
		AssertThat(health.CurrentHealth).IsEqual(96);
		AssertThat(model.CooldownRemaining).IsEqual(2f);
	}

	// #385: attribute-bound values keep the running cooldown; a changed cooldown attribute keeps the progress.
	private static (AttributeSet Set, AttackSystem Attacks, AttackModel Model, DamageSystem Damage) AttributeBoundAttacker(float cooldown)
	{
		var set = new AttributeSet(Registry());
		var attributes = new AttackAttributes(Damage, Range, Cooldown);
		var profile = new AttackProfile(10f, 4, cooldown);
		attributes.Seed(set, A, profile);
		var targets = new Targets();
		targets.States[B] = new TargetState(new Vec2(3f, 0f), 0f, 1, true);
		var damage = new DamageSystem();
		damage.Register(B, 100);
		return (set, new AttackSystem(damage, targets, set, attributes), new AttackModel(profile), damage);
	}

	private static readonly AttackerState Origin = new(new Vec2(0f, 0f), 0f, 0);

	[TestCase]
	public void AttributeBuffsKeepTheRunningCooldown()
	{
		var (set, attacks, model, damage) = AttributeBoundAttacker(2f);
		AssertThat(attacks.TryAttack(A, Origin, model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.None);
		attacks.Tick(A, model, 0.5f);
		Add(set, A, Damage, ModifierOp.Multiply, 2f);
		Add(set, A, Range, ModifierOp.Add, 5f);
		attacks.Tick(A, model, 0.5f);
		AssertThat(model.CooldownRemaining).IsEqual(1f);
		AssertThat(attacks.TryAttack(A, Origin, model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.OnCooldown);
		attacks.Tick(A, model, 1f);
		AssertThat(attacks.TryAttack(A, Origin, model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.None);
		damage.TryGetModel(B, out var health);
		AssertThat(health.CurrentHealth).IsEqual(88); // 100 - 4 - 8
	}

	[TestCase]
	public void ACooldownAttributeChangeScalesTheRemainingTime()
	{
		var (set, attacks, model, _) = AttributeBoundAttacker(2f);
		AssertThat(attacks.TryAttack(A, Origin, model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.None);
		attacks.Tick(A, model, 1f); // half waited
		var haste = Add(set, A, Cooldown, ModifierOp.Multiply, 0.5f);
		attacks.Tick(A, model, 0f);
		AssertThat(model.CooldownRemaining).IsEqual(0.5f); // half of 1 s
		set.RemoveModifier(haste);
		attacks.Tick(A, model, 0.5f); // back to 2 s: 1 s left, then 0.5 s passes
		AssertThat(model.CooldownRemaining).IsEqual(0.5f);
		Add(set, A, Cooldown, ModifierOp.Multiply, 0f); // cooldown 0: ready at once
		AssertThat(attacks.TryAttack(A, Origin, model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.None);
		AssertThat(model.CooldownRemaining).IsEqual(0f);
	}

	[TestCase]
	public void ACooldownAttributeChangeAppliesToTheNextCheckBeforeATick()
	{
		var (set, attacks, model, _) = AttributeBoundAttacker(1f);
		AssertThat(attacks.TryAttack(A, Origin, model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.None);
		attacks.Tick(A, model, 0.5f);
		Add(set, A, Cooldown, ModifierOp.Multiply, 0f);
		AssertThat(attacks.TryAttack(A, Origin, model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.None);
	}

	[TestCase]
	public void AStaticProfileEditIsNotScaledTwiceWithBoundCooldown()
	{
		var (set, attacks, model, _) = AttributeBoundAttacker(2f);
		Add(set, A, Cooldown, ModifierOp.Multiply, 0.5f); // evaluated 1 s
		AssertThat(attacks.TryAttack(A, Origin, model, AttackTarget.ForEntity(B))).IsEqual(AttackFailure.None);
		attacks.Tick(A, model, 0.5f); // half of 1 s waited
		model.Profile = model.Profile with { Damage = 9 }; // the static profile's cooldown is unchanged
		attacks.Tick(A, model, 0f);
		AssertThat(model.CooldownRemaining).IsEqual(0.5f);
	}

	[TestCase]
	public void AttributeCooldownChangesReplayIdentically()
	{
		float[] Run()
		{
			var (set, attacks, model, _) = AttributeBoundAttacker(1.7f);
			var trace = new List<float>();
			var modifiers = new List<ModifierId>();
			for (int i = 0; i < 60; i++)
			{
				if (i % 9 == 4)
				{
					modifiers.Add(Add(set, A, Cooldown, ModifierOp.Multiply, 0.6f + (i % 4) * 0.3f));
				}
				if (i % 13 == 12 && modifiers.Count > 0)
				{
					set.RemoveModifier(modifiers[0]);
					modifiers.RemoveAt(0);
				}
				attacks.TryAttack(A, Origin, model, AttackTarget.ForEntity(B));
				attacks.Tick(A, model, 1f / 30f);
				trace.Add(model.CooldownRemaining);
			}
			return trace.ToArray();
		}
		AssertThat(Run()).IsEqual(Run());
	}

	[TestCase]
	public void AttackDamageRoundsHalfAwayFromZeroAndFloorsAtZero()
	{
		var set = new AttributeSet(Registry());
		var attributes = new AttackAttributes(Damage, AttributeId.None, AttributeId.None);
		var profile = new AttackProfile(5f, 1, 1f);
		set.SetBase(A, Damage, 2.5f);
		AssertThat(attributes.Resolve(set, A, profile).Damage).IsEqual(3);
		set.SetBase(A, Damage, 0.4f);
		AssertThat(attributes.Resolve(set, A, profile).Damage).IsEqual(0);
		AssertThat(attributes.Resolve(set, A, profile).Range).IsEqual(5f);
	}

	// ---- GDScript bridge ----------------------------------------------------------------------

	[TestCase]
	public void BridgeConfiguresFromDictionariesAndRunsBatches()
	{
		var bridge = new AttributeBridge();
		var bad = new Godot.Collections.Array<Godot.Collections.Dictionary>
		{
			new() { ["id"] = 0, ["key"] = "damage", ["unit"] = "hp", ["default"] = 5f, ["min"] = 0f, ["max"] = 1f },
		};
		AssertThat(bridge.configure(bad)).IsEqual("InvalidRange");
		AssertThat(bridge.is_configured()).IsFalse();

		var good = new Godot.Collections.Array<Godot.Collections.Dictionary>
		{
			new() { ["id"] = 4, ["key"] = "damage", ["unit"] = "hp", ["default"] = 10f, ["min"] = 0f, ["max"] = 500f },
		};
		AssertThat(bridge.configure(good)).IsEqual("");
		AssertThat(bridge.get_attribute_id("damage")).IsEqual(4);
		var entities = new[] { A.ToGodot(), B.ToGodot() };
		AssertThat(bridge.set_base_batch(entities, 4, new[] { 1f, 2f })).IsEqual("");
		var ids = bridge.add_modifier_batch(entities, 4, 0, 3f, 7, 0, 0, -1);
		AssertThat(ids.Length).IsEqual(2);
		var values = bridge.evaluate_batch(new[] { A.ToGodot(), B.ToGodot(), C.ToGodot() }, 4);
		AssertThat(values[0]).IsEqual(4f);
		AssertThat(values[1]).IsEqual(5f);
		AssertThat(float.IsNaN(values[2])).IsTrue();
		AssertThat(bridge.remove_modifier_batch(ids)).IsEqual(2);
		AssertThat(bridge.remove_modifier_batch(ids)).IsEqual(0);
		AssertThat(bridge.evaluate_batch(entities, 4)[0]).IsEqual(1f);
		AssertThat(bridge.add_modifier_batch(entities, 4, 0, float.NaN, 7, 0, 0, -1).Length).IsEqual(0);
		AssertThat(bridge.get_last_error()).IsEqual("NonFiniteValue");
	}
}
