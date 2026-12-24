namespace Cohors.Tests;

using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Formation;
using Cohors.Gameplay;
using static GdUnit4.Assertions;

/// <summary>M9-01: logical squads and group membership (C-19): lifecycle, invariants, batches, orders.</summary>
[TestSuite]
[RequireGodotRuntime]
public class SquadRegistryTest
{
	private static readonly EntityId A = new(1, 1);
	private static readonly EntityId B = new(2, 1);
	private static readonly EntityId C = new(3, 1);
	private static readonly EntityId D = new(4, 1);
	private static readonly EntityId Enemy = new(9, 1);

	private static SquadRegistry Make(HashSet<EntityId>? dead = null, EmptySquadPolicy empty = EmptySquadPolicy.Keep) =>
		new(id => dead == null || !dead.Contains(id), empty);

	private static SquadId Filled(SquadRegistry registry, params EntityId[] members)
	{
		var squad = registry.Create();
		foreach (var member in members)
		{
			AssertThat(registry.Add(squad, member).Applied).IsTrue();
		}
		return squad;
	}

	private static EntityId[] Ids(SquadSnapshot snapshot) => snapshot.Members.Select(m => m.Id).ToArray();

	private sealed class Sink : ISquadOrderSink
	{
		public readonly List<(EntityId, PlanePoint)> Moves = new();
		public readonly List<(EntityId, EntityId)> Attacks = new();
		public readonly HashSet<EntityId> Refuse = new();

		public bool Move(EntityId member, PlanePoint destination)
		{
			Moves.Add((member, destination));
			return !Refuse.Contains(member);
		}

		public bool Attack(EntityId member, EntityId target)
		{
			Attacks.Add((member, target));
			return !Refuse.Contains(member);
		}
	}

	[TestCase]
	public void EmptySquadKeepsNoLeaderAndCanBeFilledLater()
	{
		var registry = Make();
		var squad = registry.Create();
		var snapshot = registry.Get(squad)!;
		AssertThat(snapshot.Count).IsEqual(0);
		AssertThat(snapshot.Leader.IsValid).IsFalse();
		registry.Add(squad, A);
		AssertThat(registry.Get(squad)!.Leader == A).IsTrue();
	}

	[TestCase]
	public void EmptyPolicyDissolveEndsTheSquadWhenLastMemberLeaves()
	{
		var registry = Make(empty: EmptySquadPolicy.Dissolve);
		var squad = Filled(registry, A);
		registry.DrainEvents();
		AssertThat(registry.Remove(squad, A).Applied).IsTrue();
		AssertThat(registry.Contains(squad)).IsFalse();
		AssertThat(registry.Get(squad)).IsNull();
		var kinds = registry.DrainEvents().Select(e => e.Kind).ToArray();
		AssertThat(kinds.SequenceEqual(new[] { SquadEventKind.MemberRemoved, SquadEventKind.LeaderChanged, SquadEventKind.Dissolved })).IsTrue();
	}

	[TestCase]
	public void KeepPolicyRetainsEmptySquadAfterLastRemoval()
	{
		var registry = Make();
		var squad = Filled(registry, A);
		registry.Remove(squad, A);
		AssertThat(registry.Contains(squad)).IsTrue();
		AssertThat(registry.Get(squad)!.Leader.IsValid).IsFalse();
	}

	[TestCase]
	public void LeaderRemovalElectsEarliestSurvivorThenNone()
	{
		var registry = Make();
		var squad = Filled(registry, A, B, C);
		AssertThat(registry.Get(squad)!.Leader == A).IsTrue();
		registry.Remove(squad, A);
		AssertThat(registry.Get(squad)!.Leader == B).IsTrue();
		registry.Remove(squad, B);
		registry.Remove(squad, C);
		AssertThat(registry.Get(squad)!.Leader.IsValid).IsFalse();
		AssertThat(registry.DrainEvents().Last(e => e.Kind == SquadEventKind.LeaderChanged).Member.IsValid).IsFalse();
	}

	[TestCase]
	public void RemovingANonLeaderKeepsTheLeader()
	{
		var registry = Make();
		var squad = Filled(registry, A, B);
		registry.Remove(squad, B);
		AssertThat(registry.Get(squad)!.Leader == A).IsTrue();
	}

	[TestCase]
	public void ExplicitLeaderMustBeAMemberAndSurvivesOtherRemovals()
	{
		var registry = Make();
		var squad = Filled(registry, A, B, C);
		AssertThat(registry.SetLeader(squad, D).Failures[0].Reason).IsEqual(SquadFailure.NotMember);
		AssertThat(registry.SetLeader(squad, C).Applied).IsTrue();
		registry.Remove(squad, A);
		AssertThat(registry.Get(squad)!.Leader == C).IsTrue();
		registry.SetLeader(squad, EntityId.Invalid);
		AssertThat(registry.Get(squad)!.Leader == B).IsTrue();
	}

	private sealed class LatestJoinPolicy : ISquadLeaderPolicy
	{
		public EntityId Elect(SquadId squad, IReadOnlyList<SquadMember> members) => members[^1].Id;
	}

	[TestCase]
	public void GameSuppliedLeaderPolicyReplacesTheDefault()
	{
		var registry = new SquadRegistry(null, EmptySquadPolicy.Keep, new LatestJoinPolicy());
		var squad = Filled(registry, A, B, C);
		registry.Remove(squad, A);
		registry.SetLeader(squad, EntityId.Invalid);
		AssertThat(registry.Get(squad)!.Leader == C).IsTrue();
	}

	[TestCase]
	public void DuplicateMembershipIsRejectedInSameAndOtherSquad()
	{
		var registry = Make();
		var one = Filled(registry, A);
		var two = Filled(registry, B);
		AssertThat(registry.Add(one, A).Failures[0].Reason).IsEqual(SquadFailure.AlreadyMember);
		AssertThat(registry.Add(two, A).Failures[0].Reason).IsEqual(SquadFailure.AlreadyMember);
		AssertThat(registry.Get(two)!.Contains(A)).IsFalse();
		AssertThat(registry.TryGetSquadOf(A, out var owner)).IsTrue();
		AssertThat(owner == one).IsTrue();
	}

	[TestCase]
	public void StaleAndInvalidIdsAreRejected()
	{
		var dead = new HashSet<EntityId> { B };
		var registry = Make(dead);
		var squad = registry.Create();
		AssertThat(registry.Add(squad, B).Failures[0].Reason).IsEqual(SquadFailure.StaleEntity);
		AssertThat(registry.Add(squad, EntityId.Invalid).Failures[0].Reason).IsEqual(SquadFailure.InvalidEntity);
		AssertThat(registry.Add(SquadId.Invalid, A).Failures[0].Reason).IsEqual(SquadFailure.UnknownSquad);
		AssertThat(registry.Get(squad)!.Count).IsEqual(0);
	}

	[TestCase]
	public void DissolvedSquadIdStaysStaleAfterSlotReuse()
	{
		var registry = Make();
		var old = Filled(registry, A);
		AssertThat(registry.Dissolve(old)).IsTrue();
		AssertThat(registry.Dissolve(old)).IsFalse();
		AssertThat(registry.TryGetSquadOf(A, out _)).IsFalse();
		var reused = registry.Create();
		AssertThat(reused.Index).IsEqual(old.Index);
		AssertThat(reused.Generation).IsNotEqual(old.Generation);
		AssertThat(registry.Add(old, B).Failures[0].Reason).IsEqual(SquadFailure.UnknownSquad);
		AssertThat(registry.Get(old)).IsNull();
		AssertThat(registry.Get(reused)!.Count).IsEqual(0);
	}

	[TestCase]
	public void TransferMovesMemberAndKeepsJoinSequenceOrder()
	{
		var registry = Make();
		var one = Filled(registry, A, B);
		var two = Filled(registry, C);
		AssertThat(registry.Transfer(A, two).Applied).IsTrue();
		AssertThat(Ids(registry.Get(one)!).SequenceEqual(new[] { B })).IsTrue();
		AssertThat(Ids(registry.Get(two)!).SequenceEqual(new[] { C, A })).IsTrue();
		AssertThat(registry.Get(one)!.Leader == B).IsTrue();
		AssertThat(registry.Get(two)!.Leader == C).IsTrue();
	}

	[TestCase]
	public void FailedTransferLeavesOldMembershipUnchanged()
	{
		var registry = Make();
		var one = Filled(registry, A, B);
		var gone = Filled(registry);
		registry.Dissolve(gone);
		var version = registry.Version;
		AssertThat(registry.Transfer(A, gone).Failures[0].Reason).IsEqual(SquadFailure.UnknownSquad);
		AssertThat(registry.Transfer(A, one).Failures[0].Reason).IsEqual(SquadFailure.SameSquad);
		AssertThat(registry.Transfer(D, one).Failures[0].Reason).IsEqual(SquadFailure.NotMember);
		AssertThat(Ids(registry.Get(one)!).SequenceEqual(new[] { A, B })).IsTrue();
		AssertThat(registry.Version).IsEqual(version);
	}

	[TestCase]
	public void TransferOutOfDissolvePolicySquadEndsItAfterTheMemberLands()
	{
		var registry = Make(empty: EmptySquadPolicy.Dissolve);
		var one = Filled(registry, A);
		var two = Filled(registry, B);
		AssertThat(registry.Transfer(A, two).Applied).IsTrue();
		AssertThat(registry.Contains(one)).IsFalse();
		AssertThat(registry.TryGetSquadOf(A, out var owner) && owner == two).IsTrue();
	}

	[TestCase]
	public void BatchIsAtomicWhenAnyChangeFails()
	{
		var registry = Make();
		var one = Filled(registry, A);
		var two = registry.Create();
		registry.DrainEvents();
		var version = registry.Version;
		var result = registry.Apply(new[]
		{
			SquadChange.Add(two, B),
			SquadChange.Transfer(A, two),
			SquadChange.Add(two, A), // A is a member by now: rejected
			SquadChange.Remove(one, D), // not a member: rejected
		});
		AssertThat(result.Applied).IsFalse();
		AssertThat(result.Failures.Select(f => (f.Index, f.Reason)).SequenceEqual(new[] { (2, SquadFailure.AlreadyMember), (3, SquadFailure.NotMember) })).IsTrue();
		AssertThat(result.Events.Count).IsEqual(0);
		AssertThat(registry.DrainEvents().Count).IsEqual(0);
		AssertThat(registry.Version).IsEqual(version);
		AssertThat(Ids(registry.Get(one)!).SequenceEqual(new[] { A })).IsTrue();
		AssertThat(registry.Get(two)!.Count).IsEqual(0);
		AssertThat(registry.TryGetSquadOf(B, out _)).IsFalse();
	}

	[TestCase]
	public void BatchChangesSeeEarlierChangesAndEventsFollowBatchOrder()
	{
		var registry = Make();
		var one = registry.Create();
		var two = registry.Create();
		registry.DrainEvents();
		var result = registry.Apply(new[] { SquadChange.Add(one, A), SquadChange.Add(one, B), SquadChange.Transfer(A, two), SquadChange.Remove(one, B) });
		AssertThat(result.Applied).IsTrue();
		var sequences = result.Events.Select(e => e.Sequence).ToArray();
		AssertThat(sequences.SequenceEqual(Enumerable.Range(0, sequences.Length).Select(i => sequences[0] + i))).IsTrue();
		var summary = result.Events.Select(e => (e.Kind, e.Squad, e.Member)).ToArray();
		AssertThat(summary.SequenceEqual(new[]
		{
			(SquadEventKind.MemberAdded, one, A),
			(SquadEventKind.LeaderChanged, one, A),
			(SquadEventKind.MemberAdded, one, B),
			(SquadEventKind.MemberRemoved, one, A),
			(SquadEventKind.LeaderChanged, one, B),
			(SquadEventKind.MemberAdded, two, A),
			(SquadEventKind.LeaderChanged, two, A),
			(SquadEventKind.MemberRemoved, one, B),
			(SquadEventKind.LeaderChanged, one, EntityId.Invalid),
		})).IsTrue();
		AssertThat(result.Events.First(e => e.Kind == SquadEventKind.MemberRemoved).Reason).IsEqual(SquadRemovalReason.Transferred);
	}

	[TestCase]
	public void DespawnRemovesMemberAndReelectsLeader()
	{
		var registry = Make();
		var squad = Filled(registry, A, B);
		registry.DrainEvents();
		AssertThat(registry.Despawn(A)).IsTrue();
		AssertThat(registry.Despawn(A)).IsFalse();
		AssertThat(registry.TryGetSquadOf(A, out _)).IsFalse();
		AssertThat(registry.Get(squad)!.Leader == B).IsTrue();
		AssertThat(registry.DrainEvents().First().Reason).IsEqual(SquadRemovalReason.Despawned);
		AssertThat(registry.Despawn(new[] { B, D })).IsEqual(1);
	}

	[TestCase]
	public void PruneLeavesNoStaleMembershipInJoinOrder()
	{
		var dead = new HashSet<EntityId>();
		var registry = Make(dead);
		var one = Filled(registry, A, B);
		var two = Filled(registry, C, D);
		registry.DrainEvents();
		dead.Add(D);
		dead.Add(A);
		AssertThat(registry.Prune()).IsEqual(2);
		AssertThat(Ids(registry.Get(one)!).SequenceEqual(new[] { B })).IsTrue();
		AssertThat(Ids(registry.Get(two)!).SequenceEqual(new[] { C })).IsTrue();
		var removed = registry.DrainEvents().Where(e => e.Kind == SquadEventKind.MemberRemoved).Select(e => e.Member).ToArray();
		AssertThat(removed.SequenceEqual(new[] { A, D })).IsTrue();
		AssertThat(registry.Prune()).IsEqual(0);
	}

	[TestCase]
	public void SnapshotIsImmutableAndOrderedBySquadIndex()
	{
		var registry = Make();
		var one = Filled(registry, A);
		var two = Filled(registry, B);
		var before = registry.Snapshot();
		registry.Add(one, C);
		registry.Dissolve(two);
		AssertThat(before.Count).IsEqual(2);
		AssertThat(before[0].Id == one && before[1].Id == two).IsTrue();
		AssertThat(before[0].Count).IsEqual(1);
		AssertThat(registry.Snapshot().Count).IsEqual(1);
	}

	[TestCase]
	public void EquivalentInputsGiveEqualSnapshotsAndEvents()
	{
		static (string, string) Run()
		{
			var registry = Make();
			var one = registry.Create();
			var two = registry.Create();
			registry.Apply(new[] { SquadChange.Add(one, A), SquadChange.Add(one, B), SquadChange.Add(two, C) });
			registry.Transfer(B, two);
			registry.Despawn(A);
			var state = string.Join(";", registry.Snapshot().Select(s => $"{s.Id}:{s.Leader}:" + string.Join(",", s.Members.Select(m => $"{m.Id}@{m.JoinSequence}"))));
			var events = string.Join(";", registry.DrainEvents());
			return (state, events);
		}
		AssertThat(Run()).IsEqual(Run());
	}

	[TestCase]
	public void MembershipDoesNotCollapseIndividualEntities()
	{
		var registry = Make();
		var squad = Filled(registry, A, B);
		// An entity outside any squad stays addressable on its own path; squad members are still plain IDs.
		AssertThat(registry.TryGetSquadOf(C, out _)).IsFalse();
		AssertThat(registry.Get(squad)!.Members.All(m => m.Id.IsValid)).IsTrue();
	}

	[TestCase]
	public void AttackFansOutOncePerLiveMemberAndReportsRejections()
	{
		var dead = new HashSet<EntityId>();
		var registry = Make(dead);
		var squad = Filled(registry, A, B, C);
		dead.Add(C);
		var sink = new Sink();
		sink.Refuse.Add(B);
		var result = SquadOrders.Attack(registry.Get(squad)!, registry.IsLive, sink, Enemy);
		AssertThat(sink.Attacks.Count).IsEqual(2);
		AssertThat(sink.Attacks.Any(a => a.Item1 == C)).IsFalse();
		AssertThat(result.Accepted.SequenceEqual(new[] { A })).IsTrue();
		AssertThat(result.Rejected.Select(r => (r.Member, r.Reason)).SequenceEqual(new[] { (B, SquadOrderRejection.Refused), (C, SquadOrderRejection.NotLive) })).IsTrue();
		AssertThat(result.Complete).IsFalse();
	}

	[TestCase]
	public void MoveUsesFormationSlotsAndFallsBackToAnchor()
	{
		var registry = Make();
		var squad = Filled(registry, A, B, C);
		var sink = new Sink();
		var slots = new[] { new PlanePoint(0, 0), new PlanePoint(10, 0) };
		var anchor = new PlanePoint(5, 5);
		var result = SquadOrders.Move(registry.Get(squad)!, registry.IsLive, sink, anchor, slots,
			id => id == A ? new PlanePoint(0, 1) : id == B ? new PlanePoint(10, 1) : new PlanePoint(50, 50));
		AssertThat(result.Complete).IsTrue();
		AssertThat(sink.Moves.Count).IsEqual(3);
		AssertThat(sink.Moves[0].Item2).IsEqual(new PlanePoint(0, 0));
		AssertThat(sink.Moves[1].Item2).IsEqual(new PlanePoint(10, 0));
		AssertThat(sink.Moves[2].Item2).IsEqual(anchor);
	}

	[TestCase]
	public void RemovedMemberGetsNoFurtherOrders()
	{
		var registry = Make();
		var squad = Filled(registry, A, B, C);
		registry.Remove(squad, B);
		var sink = new Sink();
		SquadOrders.Attack(registry.Get(squad)!, registry.IsLive, sink, Enemy);
		AssertThat(sink.Attacks.Select(a => a.Item1).SequenceEqual(new[] { A, C })).IsTrue();
	}

	[TestCase]
	public void LeaderSuccessionSkipsMembersThatAreNotLive()
	{
		var dead = new HashSet<EntityId>();
		var registry = Make(dead);
		var squad = Filled(registry, A, B, C);
		dead.Add(B);
		AssertThat(registry.Remove(squad, A).Applied).IsTrue();
		AssertThat(registry.Get(squad)!.Leader).IsEqual(C);
		dead.Add(C);
		AssertThat(registry.Remove(squad, C).Applied).IsTrue();
		AssertThat(registry.Get(squad)!.Leader).IsEqual(EntityId.Invalid);
	}
}
