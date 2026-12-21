namespace RTSFramework.Tests;

using System.Collections.Generic;
using GdUnit4;
using RTSFramework.Attributes;
using RTSFramework.Core;
using RTSFramework.Gameplay;
using static GdUnit4.Assertions;

/// <summary>M10-03: status effects contribute to a real M10-01 <see cref="AttributeSet"/> and leave no modifier behind.</summary>
[TestSuite]
public class AttributeSetEffectSinkTest
{
	private static readonly AttributeId Speed = new(0);
	private static readonly EntityId A = new(1, 1);
	private static readonly EntityId B = new(2, 1);
	private static readonly EntityId C = new(3, 1);

	private static EffectDefinition Def(int id, StackingPolicy stacking, int duration, int op = (int)ModifierOp.Add, float value = 5f,
		int max = 1, bool dispel = false, bool transfer = false) => new()
	{
		Id = new EffectDefinitionId(id), Stacking = stacking, DurationTicks = duration, MaxStacks = max,
		Dispellable = dispel, Tags = 1, Transferable = transfer,
		Modifiers = new[] { new EffectModifier(Speed.Value, op, value) },
	};

	private static (StatusEffectSystem Fx, AttributeSet Set, AttributeSetEffectSink Sink) Make()
	{
		var defs = new List<AttributeDefinition> { new(Speed, "speed", "px/s", 10f, 0f, 1000f) };
		AssertThat(AttributeRegistry.TryCreate(defs, out var registry, out _)).IsEqual(AttributeError.None);
		var set = new AttributeSet(registry!);
		var sink = new AttributeSetEffectSink(set);
		return (new StatusEffectSystem(sink, _ => true), set, sink);
	}

	private static float Speed_(AttributeSet set, EntityId e)
	{
		AssertThat(set.Evaluate(e, Speed, out var v)).IsTrue();
		return v;
	}

	private static EffectApplication App(int def, EntityId target) => new(new EffectDefinitionId(def), A, target);

	[TestCase]
	public void ApplyContributesAndMovesRevision()
	{
		var (fx, set, sink) = Make();
		fx.Register(Def(1, StackingPolicy.Independent, 5));
		var before = set.Revision;
		fx.Apply(App(1, B));
		AssertThat(set.Revision > before).IsTrue();
		AssertThat(set.ModifierCount).IsEqual(1);
		AssertThat(sink.InstanceCount).IsEqual(1);
		AssertThat(Speed_(set, B)).IsEqual(15f);
	}

	[TestCase]
	public void ExpiryRemovesEveryModifierAndMovesRevision()
	{
		var (fx, set, sink) = Make();
		fx.Register(Def(1, StackingPolicy.Independent, 3));
		fx.Apply(App(1, B));
		fx.Apply(App(1, B));
		AssertThat(set.ModifierCount).IsEqual(2);
		var before = set.Revision;
		fx.Tick(3);
		AssertThat(set.ModifierCount).IsEqual(0);
		AssertThat(sink.InstanceCount).IsEqual(0);
		AssertThat(set.Revision > before).IsTrue();
		AssertThat(Speed_(set, B)).IsEqual(10f);
	}

	[TestCase]
	public void StacksComposeAndRefreshLeavesNoOrphans()
	{
		var (fx, set, _) = Make();
		fx.Register(Def(1, StackingPolicy.BoundedStack, 5, max: 3));
		fx.Apply(App(1, B));
		fx.Apply(App(1, B));
		AssertThat(set.ModifierCount).IsEqual(2);
		AssertThat(Speed_(set, B)).IsEqual(20f);
		fx.Apply(App(1, B));
		fx.Apply(App(1, B));
		AssertThat(set.ModifierCount).IsEqual(3);
		AssertThat(Speed_(set, B)).IsEqual(25f);
		fx.Tick(5);
		AssertThat(set.ModifierCount).IsEqual(0);
	}

	[TestCase]
	public void MultiplyStacksCompound()
	{
		var (fx, set, _) = Make();
		fx.Register(Def(1, StackingPolicy.BoundedStack, 5, op: (int)ModifierOp.Multiply, value: 2f, max: 2));
		fx.Apply(App(1, B));
		fx.Apply(App(1, B));
		AssertThat(Speed_(set, B)).IsEqual(40f);
	}

	[TestCase]
	public void DispelRemovesModifiersAndMovesRevision()
	{
		var (fx, set, sink) = Make();
		fx.Register(Def(1, StackingPolicy.Independent, 10, dispel: true));
		fx.Apply(App(1, B));
		var before = set.Revision;
		AssertThat(fx.Dispel(B, 1)).IsEqual(1);
		AssertThat(set.ModifierCount).IsEqual(0);
		AssertThat(sink.InstanceCount).IsEqual(0);
		AssertThat(set.Revision > before).IsTrue();
		AssertThat(Speed_(set, B)).IsEqual(10f);
	}

	[TestCase]
	public void TargetDespawnLeavesNoOrphanEvenAfterAttributeEntityRemoval()
	{
		var (fx, set, sink) = Make();
		fx.Register(Def(1, StackingPolicy.Independent, 10));
		fx.Apply(App(1, B));
		fx.Apply(App(1, C));
		// The host drops the attribute entity first, then notifies the effect system: removal must stay idempotent.
		set.RemoveEntity(B);
		fx.OnEntitiesDestroyed(new[] { B });
		AssertThat(set.ModifierCount).IsEqual(1);
		AssertThat(sink.InstanceCount).IsEqual(1);
		fx.OnEntitiesDestroyed(new[] { C });
		AssertThat(set.ModifierCount).IsEqual(0);
		AssertThat(sink.InstanceCount).IsEqual(0);
	}

	[TestCase]
	public void ReplaceSwapsModifiers()
	{
		var (fx, set, sink) = Make();
		fx.Register(Def(1, StackingPolicy.Replace, 10));
		fx.Apply(App(1, B));
		var before = set.Revision;
		fx.Apply(App(1, B));
		AssertThat(set.Revision > before).IsTrue();
		AssertThat(set.ModifierCount).IsEqual(1);
		AssertThat(sink.InstanceCount).IsEqual(1);
	}

	[TestCase]
	public void TransferMovesModifiersToNewTarget()
	{
		var (fx, set, _) = Make();
		fx.Register(Def(1, StackingPolicy.Independent, 10, transfer: true));
		var id = fx.Apply(App(1, B)).Instance;
		AssertThat(fx.Transfer(id, C)).IsTrue();
		AssertThat(set.ModifiersOf(B).Count).IsEqual(0);
		AssertThat(set.ModifiersOf(C).Count).IsEqual(1);
		AssertThat(Speed_(set, C)).IsEqual(15f);
	}

	[TestCase]
	public void ValidateRejectsUnknownAttributeAndBadOp()
	{
		var (_, _, sink) = Make();
		AssertThat(sink.Validate(Def(1, StackingPolicy.Independent, 5))).IsEqual(AttributeError.None);
		var unknown = Def(2, StackingPolicy.Independent, 5) with { Modifiers = new[] { new EffectModifier(99, 0, 1f) } };
		AssertThat(sink.Validate(unknown)).IsEqual(AttributeError.UnknownAttribute);
		var badOp = Def(3, StackingPolicy.Independent, 5) with { Modifiers = new[] { new EffectModifier(0, 7, 1f) } };
		AssertThat(sink.Validate(badOp)).IsEqual(AttributeError.InvalidOp);
	}
}
