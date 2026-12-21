namespace RTSFramework.Tests;

using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using RTSFramework.Core;
using RTSFramework.Gameplay;
using static GdUnit4.Assertions;

/// <summary>M10-03: StatusEffectSystem lifecycle, stacking, ordering and modifier hygiene.</summary>
[TestSuite]
public class StatusEffectSystemTest
{
	private static readonly EntityId A = new(1, 1);
	private static readonly EntityId B = new(2, 1);
	private static readonly EntityId C = new(3, 1);

	private sealed class FakeSink : IEffectModifierSink
	{
		public readonly Dictionary<ulong, (EntityId Target, int Stacks, long Expires)> Live = new();
		public readonly List<string> Log = new();

		public void Set(EffectInstanceId instance, EntityId target, EntityId source, IReadOnlyList<EffectModifier> modifiers, int stacks, long expiresAtTick)
		{
			Live[instance.Value] = (target, stacks, expiresAtTick);
			Log.Add($"set {instance.Value}");
		}

		public void Remove(EffectInstanceId instance)
		{
			Live.Remove(instance.Value);
			Log.Add($"remove {instance.Value}");
		}
	}

	private sealed class Recorder : IEffectHandler
	{
		public readonly List<string> Calls;
		private readonly string _name;
		public Recorder(string name, List<string> calls) { _name = name; Calls = calls; }
		public void OnStart(EffectContext context, in EffectSnapshot effect) => Calls.Add($"{_name}.start@{context.Tick}");
		public void OnPeriodic(EffectContext context, in EffectSnapshot effect) => Calls.Add($"{_name}.period@{context.Tick}");
		public void OnEnd(EffectContext context, in EffectSnapshot effect, EffectEndReason reason) => Calls.Add($"{_name}.end:{reason}@{context.Tick}");
	}

	private sealed class Chain : IEffectHandler
	{
		public EffectApplication? OnEndApply;
		public void OnStart(EffectContext context, in EffectSnapshot effect) { }
		public void OnPeriodic(EffectContext context, in EffectSnapshot effect) { }
		public void OnEnd(EffectContext context, in EffectSnapshot effect, EffectEndReason reason)
		{
			if (OnEndApply is { } next) { context.RequestApply(next); }
		}
	}

	private sealed class Immune : IEffectImmunityPolicy
	{
		public bool IsImmune(EntityId target, EffectDefinition definition) => target == C;
	}

	private static readonly EffectModifier[] Mods = { new(1, 0, 5f) };

	private static EffectDefinition Def(int id, StackingPolicy stacking, int duration = 10, int period = 0, int max = 1,
		bool dispel = false, ulong tags = 0, bool transfer = false, SourceDestroyedPolicy onSource = SourceDestroyedPolicy.Keep) => new()
	{
		Id = new EffectDefinitionId(id), Stacking = stacking, DurationTicks = duration, PeriodTicks = period, MaxStacks = max,
		Dispellable = dispel, Tags = tags, Transferable = transfer, OnSourceDestroyed = onSource, Modifiers = Mods,
	};

	private static (StatusEffectSystem Fx, FakeSink Sink, HashSet<EntityId> Dead) Make(IEffectImmunityPolicy? immunity = null)
	{
		var sink = new FakeSink();
		var dead = new HashSet<EntityId>();
		return (new StatusEffectSystem(sink, e => !dead.Contains(e), null, immunity), sink, dead);
	}

	private static EffectApplication App(int def, EntityId source, EntityId target) => new(new EffectDefinitionId(def), source, target);

	private static int Ended(StatusEffectSystem fx, EffectEndReason reason) =>
		fx.Events.Count(e => e.Kind == EffectEventKind.Ended && e.Reason == reason);

	[TestCase]
	public void ExpiresExactlyOnceAndReleasesModifiers()
	{
		var (fx, sink, _) = Make();
		fx.Register(Def(1, StackingPolicy.Independent, duration: 3));
		var r = fx.Apply(App(1, A, B));
		AssertThat(sink.Live.Count).IsEqual(1);
		fx.Tick(2);
		AssertThat(fx.ActiveCount).IsEqual(1);
		fx.Tick(3);
		AssertThat(fx.ActiveCount).IsEqual(0);
		AssertThat(sink.Live.Count).IsEqual(0);
		fx.Tick(10);
		AssertThat(Ended(fx, EffectEndReason.Expired)).IsEqual(1);
		AssertThat(fx.Remove(r.Instance)).IsFalse();
		AssertThat(fx.Events.Count(e => e.Kind == EffectEventKind.Ended)).IsEqual(1);
		AssertThat(fx.Events.Last().Snapshot.State).IsEqual(EffectState.Expired);
	}

	[TestCase]
	public void PeriodicFiresOnCadenceAndEmitsNoEventsByDefault()
	{
		var (fx, _, _) = Make();
		var calls = new List<string>();
		fx.Register(Def(1, StackingPolicy.Independent, duration: 6, period: 2), new Recorder("a", calls));
		fx.Apply(App(1, A, B));
		fx.Tick(10);
		AssertThat(string.Join(",", calls)).IsEqual("a.start@0,a.period@2,a.period@4,a.period@6,a.end:Expired@6");
		AssertThat(fx.Events.Count(e => e.Kind == EffectEventKind.Periodic)).IsEqual(0);
	}

	[TestCase]
	public void RefreshDurationKeepsIdentityAndMovesExpiry()
	{
		var (fx, sink, _) = Make();
		fx.Register(Def(1, StackingPolicy.RefreshDuration, duration: 5));
		var first = fx.Apply(App(1, A, B));
		fx.Tick(3);
		var second = fx.Apply(App(1, C, B));
		AssertThat(second.Outcome).IsEqual(EffectApplyOutcome.Refreshed);
		AssertThat(second.Instance).IsEqual(first.Instance);
		fx.Tick(7);
		AssertThat(fx.ActiveCount).IsEqual(1);
		AssertThat(sink.Live[first.Instance.Value].Expires).IsEqual(8L);
		fx.Tick(8);
		AssertThat(fx.ActiveCount).IsEqual(0);
	}

	[TestCase]
	public void IndependentInstancesHaveOwnClocks()
	{
		var (fx, _, _) = Make();
		fx.Register(Def(1, StackingPolicy.Independent, duration: 4));
		fx.Apply(App(1, A, B));
		fx.Tick(2);
		fx.Apply(App(1, A, B));
		AssertThat(fx.SnapshotsOf(B).Length).IsEqual(2);
		fx.Tick(4);
		AssertThat(fx.SnapshotsOf(B).Length).IsEqual(1);
		fx.Tick(6);
		AssertThat(fx.SnapshotsOf(B).Length).IsEqual(0);
	}

	[TestCase]
	public void ReplaceEndsOldAndStartsNew()
	{
		var (fx, sink, _) = Make();
		fx.Register(Def(1, StackingPolicy.Replace));
		var first = fx.Apply(App(1, A, B));
		var second = fx.Apply(App(1, C, B));
		AssertThat(second.Outcome).IsEqual(EffectApplyOutcome.Replaced);
		AssertThat(second.Instance == first.Instance).IsFalse();
		AssertThat(Ended(fx, EffectEndReason.Replaced)).IsEqual(1);
		AssertThat(sink.Live.Count).IsEqual(1);
		AssertThat(fx.SnapshotsOf(B)[0].Source).IsEqual(C);
	}

	[TestCase]
	public void BoundedStackCountsUpToCapAndRefreshes()
	{
		var (fx, sink, _) = Make();
		fx.Register(Def(1, StackingPolicy.BoundedStack, duration: 5, max: 2));
		var id = fx.Apply(App(1, A, B)).Instance;
		fx.Tick(1);
		fx.Apply(App(1, A, B));
		fx.Tick(2);
		fx.Apply(App(1, A, B));
		var snap = fx.SnapshotsOf(B).Single();
		AssertThat(snap.Stacks).IsEqual(2);
		AssertThat(snap.ExpiresAtTick).IsEqual(7L);
		AssertThat(sink.Live[id.Value].Stacks).IsEqual(2);
	}

	[TestCase]
	public void RejectLeavesExistingUntouched()
	{
		var (fx, _, _) = Make();
		fx.Register(Def(1, StackingPolicy.Reject));
		var first = fx.Apply(App(1, A, B));
		var second = fx.Apply(App(1, C, B));
		AssertThat(second.Outcome).IsEqual(EffectApplyOutcome.RejectedStacking);
		AssertThat(second.Applied).IsFalse();
		AssertThat(fx.SnapshotsOf(B).Single().Instance).IsEqual(first.Instance);
		AssertThat(fx.Events.Count).IsEqual(1);
	}

	[TestCase]
	public void ImmunityDeadEntitiesAndUnknownDefinitionsAreRefused()
	{
		var (fx, sink, dead) = Make(new Immune());
		fx.Register(Def(1, StackingPolicy.Independent));
		AssertThat(fx.Apply(App(1, A, C)).Outcome).IsEqual(EffectApplyOutcome.RejectedImmune);
		dead.Add(B);
		AssertThat(fx.Apply(App(1, A, B)).Outcome).IsEqual(EffectApplyOutcome.RejectedInvalidEntity);
		AssertThat(fx.Apply(App(99, A, A)).Outcome).IsEqual(EffectApplyOutcome.UnknownDefinition);
		AssertThat(sink.Live.Count).IsEqual(0);
		AssertThat(fx.ActiveCount).IsEqual(0);
	}

	[TestCase]
	public void SourceDestroyedFollowsPolicyAndTargetDestroyedEndsAll()
	{
		var (fx, sink, _) = Make();
		fx.Register(Def(1, StackingPolicy.Independent, duration: 0, onSource: SourceDestroyedPolicy.Remove));
		fx.Register(Def(2, StackingPolicy.Independent, duration: 0, onSource: SourceDestroyedPolicy.Keep));
		fx.Apply(App(1, A, B));
		fx.Apply(App(2, A, B));
		AssertThat(fx.OnEntitiesDestroyed(new[] { A })).IsEqual(1);
		AssertThat(Ended(fx, EffectEndReason.SourceDestroyed)).IsEqual(1);
		AssertThat(fx.SnapshotsOf(B).Length).IsEqual(1);
		AssertThat(fx.OnEntitiesDestroyed(new[] { B })).IsEqual(1);
		AssertThat(Ended(fx, EffectEndReason.TargetDestroyed)).IsEqual(1);
		AssertThat(sink.Live.Count).IsEqual(0);
		AssertThat(fx.OnEntitiesDestroyed(new[] { A, B })).IsEqual(0);
	}

	[TestCase]
	public void DispelHonoursPolicyAndTags()
	{
		var (fx, _, _) = Make();
		fx.Register(Def(1, StackingPolicy.Independent, dispel: true, tags: 1));
		fx.Register(Def(2, StackingPolicy.Independent, dispel: true, tags: 2));
		fx.Register(Def(3, StackingPolicy.Independent, dispel: false, tags: 1));
		fx.Apply(App(1, A, B));
		fx.Apply(App(2, A, B));
		fx.Apply(App(3, A, B));
		AssertThat(fx.Dispel(B, 1)).IsEqual(1);
		AssertThat(Ended(fx, EffectEndReason.Dispelled)).IsEqual(1);
		AssertThat(fx.SnapshotsOf(B).Length).IsEqual(2);
	}

	[TestCase]
	public void TransferMovesModifiersAndKeepsClock()
	{
		var (fx, sink, _) = Make(new Immune());
		fx.Register(Def(1, StackingPolicy.Independent, duration: 10, transfer: true));
		fx.Register(Def(2, StackingPolicy.Independent, duration: 10, transfer: false));
		var id = fx.Apply(App(1, A, B)).Instance;
		var fixedId = fx.Apply(App(2, A, B)).Instance;
		AssertThat(fx.Transfer(fixedId, A)).IsFalse();
		AssertThat(fx.Transfer(id, C)).IsFalse();
		AssertThat(fx.Transfer(id, A)).IsTrue();
		AssertThat(sink.Live[id.Value].Target).IsEqual(A);
		AssertThat(fx.SnapshotsOf(B).Length).IsEqual(1);
		AssertThat(fx.SnapshotsOf(A).Single().ExpiresAtTick).IsEqual(10L);
		fx.Tick(10);
		AssertThat(sink.Live.Count).IsEqual(0);
	}

	[TestCase]
	public void SameTickOrderIsPeriodicThenExpiryThenRequestsByInstanceId()
	{
		var (fx, _, _) = Make();
		var calls = new List<string>();
		fx.Register(Def(1, StackingPolicy.Independent, duration: 4, period: 4), new Recorder("x", calls));
		fx.Register(Def(2, StackingPolicy.Independent, duration: 4, period: 2), new Recorder("y", calls));
		fx.Apply(App(1, A, B));
		fx.Apply(App(2, A, C));
		calls.Clear();
		fx.Tick(4);
		AssertThat(string.Join(",", calls)).IsEqual("y.period@2,x.period@4,y.period@4,x.end:Expired@4,y.end:Expired@4");
	}

	[TestCase]
	public void HandlerRequestsCommitAtEndOfTickAndCanChain()
	{
		var (fx, sink, _) = Make();
		var chain = new Chain { OnEndApply = App(2, A, B) };
		fx.Register(Def(1, StackingPolicy.Independent, duration: 2), chain);
		fx.Register(Def(2, StackingPolicy.Independent, duration: 3));
		fx.Apply(App(1, A, B));
		fx.Tick(2);
		var next = fx.SnapshotsOf(B).Single();
		AssertThat(next.Definition).IsEqual(new EffectDefinitionId(2));
		AssertThat(next.StartTick).IsEqual(2L);
		fx.Tick(5);
		AssertThat(sink.Live.Count).IsEqual(0);
	}

	[TestCase]
	public void BatchApplyAndRemoveAreOrderedAndIdempotent()
	{
		var (fx, sink, _) = Make();
		fx.Register(Def(1, StackingPolicy.Independent));
		var requests = new[] { App(1, A, B), App(1, A, B), App(99, A, B) };
		var results = new EffectApplyResult[3];
		fx.ApplyBatch(requests, results);
		AssertThat(results[0].Instance.Value).IsEqual(1UL);
		AssertThat(results[1].Instance.Value).IsEqual(2UL);
		AssertThat(results[2].Outcome).IsEqual(EffectApplyOutcome.UnknownDefinition);
		var ids = new[] { results[1].Instance, results[0].Instance, results[1].Instance };
		AssertThat(fx.RemoveBatch(ids)).IsEqual(2);
		AssertThat(sink.Live.Count).IsEqual(0);
		AssertThat(Ended(fx, EffectEndReason.Removed)).IsEqual(2);
		AssertThat(fx.Events.Where(e => e.Kind == EffectEventKind.Ended).Select(e => e.Snapshot.Instance.Value).ToArray()).IsEqual(new[] { 1UL, 2UL });
	}

	[TestCase]
	public void SnapshotsAreImmutableCopies()
	{
		var (fx, _, _) = Make();
		fx.Register(Def(1, StackingPolicy.RefreshDuration, duration: 5));
		fx.Apply(App(1, A, B));
		var before = fx.SnapshotsOf(B);
		fx.Tick(2);
		fx.Apply(App(1, A, B));
		AssertThat(before[0].ExpiresAtTick).IsEqual(5L);
		AssertThat(fx.SnapshotsOf(B)[0].ExpiresAtTick).IsEqual(7L);
	}

	[TestCase]
	public void IdenticalInputsProduceIdenticalEvents()
	{
		static string Run()
		{
			var (fx, _, _) = Make();
			fx.Register(Def(1, StackingPolicy.BoundedStack, duration: 5, period: 2, max: 3));
			fx.Register(Def(2, StackingPolicy.Independent, duration: 3));
			for (var t = 0; t < 12; t++)
			{
				fx.Tick(t);
				if (t % 2 == 0) { fx.Apply(App(1, A, B)); }
				if (t % 3 == 0) { fx.Apply(App(2, B, A)); }
			}
			return string.Join("|", fx.Events.Select(e => $"{e.Kind}:{e.Tick}:{e.Snapshot.Instance.Value}:{e.Snapshot.Stacks}:{e.Reason}"));
		}
		AssertThat(Run()).IsEqual(Run());
	}

	[TestCase]
	public void InvalidDefinitionsAreRejected()
	{
		var (fx, _, _) = Make();
		AssertThat(Def(1, StackingPolicy.RefreshDuration, duration: 0).Validate()).IsNotNull();
		AssertThat(Def(1, StackingPolicy.BoundedStack, max: 0).Validate()).IsNotNull();
		AssertThat(Def(1, StackingPolicy.Independent, duration: 2, period: 5).Validate()).IsNotNull();
		fx.Register(Def(1, StackingPolicy.Independent));
		AssertThrown(() => fx.Register(Def(1, StackingPolicy.Independent))).IsInstanceOf<System.ArgumentException>();
	}
}
