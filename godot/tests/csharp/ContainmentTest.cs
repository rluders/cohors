namespace Cohors.Tests;

using System.Collections.Generic;
using System.Linq;
using Godot;
using GdUnit4;
using Cohors.Core;
using Cohors.Gameplay;
using static GdUnit4.Assertions;

/// <summary>M9-02: generic containment and garrison relationships, independent of squads and the SceneTree.</summary>
[TestSuite]
[RequireGodotRuntime]
public class ContainmentTest
{
	private static readonly EntityId Bunker = new(100, 1);
	private static readonly EntityId Truck = new(101, 1);
	private static readonly EntityId A = new(1, 1);
	private static readonly EntityId B = new(2, 1);
	private static readonly EntityId C = new(3, 1);

	private static ContainmentRegistry Make(int capacity = 2, HashSet<EntityId>? dead = null,
		ContainerDestroyedOutcome outcome = ContainerDestroyedOutcome.Eject, OccupantMode mode = OccupantMode.Active)
	{
		var registry = new ContainmentRegistry(id => id.IsValid && (dead == null || !dead.Contains(id)));
		registry.RegisterContainer(Bunker, new ContainmentRules { Capacity = capacity, OnContainerDestroyed = outcome, OccupantMode = mode });
		registry.RegisterContainer(Truck, new ContainmentRules { Capacity = 1 });
		return registry;
	}

	[TestCase]
	public void EnterRespectsCapacityAndKeepsJoinOrder()
	{
		var r = Make();
		AssertThat(r.Enter(Bunker, A)).IsEqual(ContainmentResult.Ok);
		AssertThat(r.Enter(Bunker, B)).IsEqual(ContainmentResult.Ok);
		AssertThat(r.Enter(Bunker, C)).IsEqual(ContainmentResult.CapacityExceeded);
		var snap = r.Snapshot(Bunker)!;
		AssertThat(snap.Occupants.SequenceEqual(new[] { A, B })).IsTrue();
		AssertThat(r.IsContained(C)).IsFalse();
		AssertThat(r.Events.Count).IsEqual(2);
	}

	[TestCase]
	public void SameTickBatchCannotExceedCapacity()
	{
		var r = Make();
		var results = r.EnterBatch(Bunker, new[] { A, B, C });
		AssertThat(results[0]).IsEqual(ContainmentResult.Ok);
		AssertThat(results[1]).IsEqual(ContainmentResult.Ok);
		AssertThat(results[2]).IsEqual(ContainmentResult.CapacityExceeded);
		AssertThat(r.Snapshot(Bunker)!.Occupants.Count).IsEqual(2);
	}

	[TestCase]
	public void AllOrNothingBatchChangesNothingOnFailure()
	{
		var r = Make();
		var results = r.EnterBatch(Bunker, new[] { A, B, C }, allOrNothing: true);
		AssertThat(results[0]).IsEqual(ContainmentResult.BatchAborted);
		AssertThat(results[2]).IsEqual(ContainmentResult.CapacityExceeded);
		AssertThat(r.Snapshot(Bunker)!.Occupants.Count).IsEqual(0);
		AssertThat(r.Events.Count).IsEqual(0);
	}

	[TestCase]
	public void BatchRejectsDuplicates()
	{
		var r = Make();
		var results = r.EnterBatch(Bunker, new[] { A, A });
		AssertThat(results[1]).IsEqual(ContainmentResult.DuplicateInBatch);
		AssertThat(r.Snapshot(Bunker)!.Occupants.Count).IsEqual(1);
	}

	[TestCase]
	public void EntityCannotOccupyTwoContainers()
	{
		var r = Make();
		r.Enter(Bunker, A);
		AssertThat(r.Enter(Truck, A)).IsEqual(ContainmentResult.AlreadyContained);
		AssertThat(r.Enter(Bunker, A)).IsEqual(ContainmentResult.AlreadyContained);
		AssertThat(r.ContainerOf(A) == Bunker).IsTrue();
	}

	[TestCase]
	public void AcceptancePolicyIsCheckedBeforeMutation()
	{
		var r = new ContainmentRegistry();
		r.RegisterContainer(Bunker, new ContainmentRules { Capacity = 5, Acceptance = (_, o) => o != B });
		AssertThat(r.Enter(Bunker, B)).IsEqual(ContainmentResult.Rejected);
		AssertThat(r.Enter(Bunker, A)).IsEqual(ContainmentResult.Ok);
		AssertThat(r.IsContained(B)).IsFalse();
	}

	[TestCase]
	public void StaleEntitiesCannotEnterOrStay()
	{
		var dead = new HashSet<EntityId>();
		var r = Make(3, dead);
		r.Enter(Bunker, A);
		dead.Add(B);
		AssertThat(r.Enter(Bunker, B)).IsEqual(ContainmentResult.StaleOccupant);
		dead.Add(A);
		AssertThat(r.Sweep()).IsEqual(1);
		AssertThat(r.Snapshot(Bunker)!.Occupants.Count).IsEqual(0);
		AssertThat(r.Events[^1].Kind).IsEqual(ContainmentEventKind.OccupantDestroyed);
		dead.Add(Truck);
		AssertThat(r.Enter(Truck, C)).IsEqual(ContainmentResult.StaleContainer);
	}

	[TestCase]
	public void SelfAndCyclicContainmentAreRejected()
	{
		var r = Make();
		AssertThat(r.Enter(Bunker, Bunker)).IsEqual(ContainmentResult.SelfContainment);
		AssertThat(r.Enter(Bunker, Truck)).IsEqual(ContainmentResult.Ok);
		AssertThat(r.Enter(Truck, Bunker)).IsEqual(ContainmentResult.WouldCreateCycle);
	}

	[TestCase]
	public void ExitIsExactlyOnce()
	{
		var r = Make();
		r.Enter(Bunker, A);
		AssertThat(r.Exit(A, Vector3.Zero)).IsEqual(ContainmentResult.Ok);
		AssertThat(r.Exit(A, Vector3.Zero)).IsEqual(ContainmentResult.NotContained);
		AssertThat(r.Events.Count(e => e.Kind == ContainmentEventKind.Exited)).IsEqual(1);
		AssertThat(r.Enter(Truck, A)).IsEqual(ContainmentResult.Ok);
	}

	[TestCase]
	public void TransferIsAtomic()
	{
		var r = Make();
		r.Enter(Bunker, A);
		r.Enter(Truck, B);
		AssertThat(r.Transfer(A, Truck)).IsEqual(ContainmentResult.CapacityExceeded);
		AssertThat(r.ContainerOf(A) == Bunker).IsTrue();
		AssertThat(r.Transfer(B, Bunker)).IsEqual(ContainmentResult.Ok);
		AssertThat(r.ContainerOf(B) == Bunker).IsTrue();
		var last = r.Events[^1];
		AssertThat(last.Kind).IsEqual(ContainmentEventKind.Transferred);
		AssertThat(last.Container == Truck && last.Other == Bunker).IsTrue();
		AssertThat(r.Transfer(B, Bunker)).IsEqual(ContainmentResult.AlreadyContained);
	}

	[TestCase]
	public void ContainerDestructionEjectsOccupantsOnce()
	{
		var r = Make();
		r.EnterBatch(Bunker, new[] { A, B });
		r.ClearEvents();
		AssertThat(r.NotifyDestroyed(Bunker)).IsTrue();
		AssertThat(r.NotifyDestroyed(Bunker)).IsFalse();
		AssertThat(r.Events.Select(e => e.Kind).SequenceEqual(new[]
		{
			ContainmentEventKind.ContainerDestroyed, ContainmentEventKind.Ejected, ContainmentEventKind.Ejected,
		})).IsTrue();
		AssertThat(r.Events[1].Occupant == A && r.Events[2].Occupant == B).IsTrue();
		AssertThat(r.IsContained(A)).IsFalse();
		AssertThat(r.Snapshot(Bunker) == null).IsTrue();
	}

	[TestCase]
	public void ContainerDestructionCanDestroyOccupantsIncludingNestedContainers()
	{
		var r = Make(2, null, ContainerDestroyedOutcome.Destroy);
		r.Enter(Bunker, Truck);
		r.Enter(Truck, A);
		r.ClearEvents();
		r.NotifyDestroyed(Bunker);
		AssertThat(r.Events.Count(e => e.Kind == ContainmentEventKind.OccupantLost)).IsEqual(1);
		AssertThat(r.IsContainer(Truck)).IsFalse();
		AssertThat(r.IsContained(A)).IsFalse();
		AssertThat(r.Events.Last().Kind).IsEqual(ContainmentEventKind.Ejected);
	}

	[TestCase]
	public void OccupantDestructionFreesCapacity()
	{
		var r = Make(1);
		r.Enter(Bunker, A);
		AssertThat(r.NotifyDestroyed(A)).IsTrue();
		AssertThat(r.NotifyDestroyed(A)).IsFalse();
		AssertThat(r.Enter(Bunker, B)).IsEqual(ContainmentResult.Ok);
	}

	[TestCase]
	public void SnapshotsAreImmutableAndSuspensionIsReported()
	{
		var r = Make(2, null, ContainerDestroyedOutcome.Eject, OccupantMode.Suspended);
		r.Enter(Bunker, A);
		var snap = r.Snapshot(Bunker)!;
		r.Enter(Bunker, B);
		AssertThat(snap.Occupants.Count).IsEqual(1);
		AssertThat(r.IsSuspended(A)).IsTrue();
		AssertThat(r.IsSuspended(C)).IsFalse();
		r.Exit(A, Vector3.Zero);
		AssertThat(r.IsSuspended(A)).IsFalse();
	}

	[TestCase]
	public void EjectAllLeavesInJoinOrder()
	{
		var r = Make();
		r.EnterBatch(Bunker, new[] { B, A });
		r.ClearEvents();
		AssertThat(r.EjectAll(Bunker)).IsEqual(2);
		AssertThat(r.Events[0].Occupant == B && r.Events[1].Occupant == A).IsTrue();
		AssertThat(r.Events.All(e => e.Kind == ContainmentEventKind.Ejected)).IsTrue();
	}

	[TestCase]
	public void StagedContentionForLastSlotHasSameWinnerInBothStagingOrders()
	{
		foreach (var aFirst in new[] { true, false })
		{
			var r = Make(1);
			if (aFirst)
			{
				r.StageEnter(7, Bunker, A);
				r.StageEnter(7, Bunker, B);
			}
			else
			{
				r.StageEnter(7, Bunker, B);
				r.StageEnter(7, Bunker, A);
			}
			var outcomes = r.Commit(10);
			AssertThat(r.ContainerOf(A) == Bunker).IsTrue();
			AssertThat(r.IsContained(B)).IsFalse();
			AssertThat(outcomes[0].Occupant == A && outcomes[0].Result == ContainmentResult.Ok).IsTrue();
			AssertThat(outcomes[1].Result).IsEqual(ContainmentResult.CapacityExceeded);
			AssertThat(r.PendingCount).IsEqual(0);
		}
	}

	[TestCase]
	public void LowerCommandSequenceWinsBeforePackedIdBreaksTies()
	{
		var r = Make(1);
		r.StageEnter(2, Bunker, A);
		r.StageEnter(1, Bunker, B);
		r.Commit(1);
		AssertThat(r.ContainerOf(B) == Bunker).IsTrue();
		AssertThat(r.IsContained(A)).IsFalse();
	}

	[TestCase]
	public void StagedExitFreesSlotForLaterSequenceInSameCommit()
	{
		var r = Make(1);
		r.Enter(Bunker, A);
		r.StageEnter(2, Bunker, B);
		r.StageExit(1, A, new Vector3(1, 0, 1));
		var outcomes = r.Commit(3);
		AssertThat(outcomes[0].Kind).IsEqual(StagedKind.Exit);
		AssertThat(outcomes[0].Container == Bunker).IsTrue();
		AssertThat(r.ContainerOf(B) == Bunker).IsTrue();
	}

	[TestCase]
	public void SlotCostsCountAgainstCapacity()
	{
		var r = new ContainmentRegistry();
		r.RegisterContainer(Bunker, new ContainmentRules { Capacity = 3, Slots = (_, o) => o == A ? 2 : 1 });
		AssertThat(r.Enter(Bunker, A)).IsEqual(ContainmentResult.Ok);
		AssertThat(r.FreeSlots(Bunker)).IsEqual(1);
		AssertThat(r.Snapshot(Bunker)!.UsedSlots).IsEqual(2);
		AssertThat(r.Enter(Bunker, B)).IsEqual(ContainmentResult.Ok);
		AssertThat(r.Enter(Bunker, C)).IsEqual(ContainmentResult.CapacityExceeded);
		r.Exit(A, Vector3.Zero);
		AssertThat(r.FreeSlots(Bunker)).IsEqual(2);
	}

	[TestCase]
	public void SlotCostsApplyToBatchesAndNonPositiveCostIsRejected()
	{
		var r = new ContainmentRegistry();
		r.RegisterContainer(Bunker, new ContainmentRules { Capacity = 3, Slots = (_, o) => o == C ? 0 : 2 });
		var results = r.EnterBatch(Bunker, new[] { A, B, C });
		AssertThat(results[0]).IsEqual(ContainmentResult.Ok);
		AssertThat(results[1]).IsEqual(ContainmentResult.CapacityExceeded);
		AssertThat(results[2]).IsEqual(ContainmentResult.Rejected);
	}

	[TestCase]
	public void ContainedEntitiesAreNonSpatialUntilTheyExit()
	{
		var r = Make();
		AssertThat(r.IsSpatial(A)).IsTrue();
		r.Enter(Bunker, A);
		AssertThat(r.IsSpatial(A)).IsFalse();
		AssertThat(r.IsSpatial(Bunker)).IsTrue();
		r.Exit(A, Vector3.Zero);
		AssertThat(r.IsSpatial(A)).IsTrue();
	}

	[TestCase]
	public void ExitIsValidatedAndBlockedExitKeepsOccupantInside()
	{
		var r = new ContainmentRegistry();
		r.RegisterContainer(Bunker, new ContainmentRules { Capacity = 2, ExitValidator = (_, _, p) => p.X >= 0 });
		r.Enter(Bunker, A);
		r.ClearEvents();
		AssertThat(r.Exit(A, new Vector3(-1, 0, 0))).IsEqual(ContainmentResult.ExitBlocked);
		AssertThat(r.IsContained(A)).IsTrue();
		AssertThat(r.Events.Count).IsEqual(0);
		AssertThat(r.Exit(A, new Vector3(2, 0, 3))).IsEqual(ContainmentResult.Ok);
		AssertThat(r.Events[0].Position == new Vector3(2, 0, 3)).IsTrue();
	}

	[TestCase]
	public void EjectionCarriesOnlyValidatedHostPositions()
	{
		var r = new ContainmentRegistry();
		r.RegisterContainer(Bunker, new ContainmentRules
		{
			Capacity = 2,
			EjectPlacement = (_, o) => o == A ? new Vector3(1, 0, 1) : new Vector3(-5, 0, 0),
			ExitValidator = (_, _, p) => p.X >= 0,
		});
		r.EnterBatch(Bunker, new[] { A, B });
		r.ClearEvents();
		r.NotifyDestroyed(Bunker);
		AssertThat(r.Events[1].Position == new Vector3(1, 0, 1)).IsTrue();
		AssertThat(r.Events[2].Position.HasValue).IsFalse();
	}

	[TestCase]
	public void EventBufferIsBoundedAndCountsDrops()
	{
		var r = new ContainmentRegistry(null, 2);
		r.RegisterContainer(Bunker, new ContainmentRules { Capacity = 5 });
		r.EnterBatch(Bunker, new[] { A, B, C });
		AssertThat(r.Events.Count).IsEqual(2);
		AssertThat(r.DroppedEvents).IsEqual(1);
		AssertThat(r.Snapshot(Bunker)!.Occupants.Count).IsEqual(3);
	}

	[TestCase]
	public void NullRulesAreRefused()
	{
		var r = new ContainmentRegistry();
		AssertThat(r.RegisterContainer(Bunker, null!)).IsFalse();
		AssertThat(r.IsContainer(Bunker)).IsFalse();
	}
}
