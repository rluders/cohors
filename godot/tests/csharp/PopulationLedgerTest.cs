namespace Cohors.Tests;

using System.Collections.Generic;
using GdUnit4;
using Cohors.Core;
using Cohors.Economy;
using Cohors.Production;
using static GdUnit4.Assertions;

/// <summary>#343: PopulationLedger and production that waits for population capacity.</summary>
[TestSuite]
public class PopulationLedgerTest
{
	private const int TeamA = 0;
	private const int TeamB = 1;
	private static readonly EntityId Barracks = new(7, 1);

	private static EntityId Id(uint index) => new(index, 1);

	private static ProductionItem Unit(int handle, double seconds = 1, int population = 1) =>
		new(handle, "unit", seconds, 0, population);

	private static (ProductionQueue Queue, List<ProductionEvent> Events) Queue(PopulationLedger ledger, int team = TeamA)
	{
		var events = new List<ProductionEvent>();
		return (new ProductionQueue(Barracks, null, (in ProductionEvent e) => events.Add(e), ledger, team), events);
	}

	private static List<ProductionEventKind> Kinds(List<ProductionEvent> events)
	{
		var kinds = new List<ProductionEventKind>();
		foreach (var e in events) { kinds.Add(e.Kind); }
		return kinds;
	}

	[TestCase]
	public void CapacityIsTheProvidersSumCappedAtTheHardMaximum()
	{
		var ledger = new PopulationLedger(hardMaximum: 25);
		AssertThat(ledger.Add(Id(1), TeamA, provides: 10, costs: 0)).IsTrue();
		AssertThat(ledger.Add(Id(2), TeamA, provides: 10, costs: 0)).IsTrue();
		AssertThat(ledger.Capacity(TeamA)).IsEqual(20);
		AssertThat(ledger.Add(Id(3), TeamA, provides: 10, costs: 0)).IsTrue();
		AssertThat(ledger.Capacity(TeamA)).IsEqual(25);
		AssertThat(ledger.Add(Id(4), TeamA, provides: 0, costs: 2)).IsTrue();
		AssertThat(ledger.Add(Id(5), TeamA, provides: 0, costs: 3)).IsTrue();
		AssertThat(ledger.Used(TeamA)).IsEqual(5);
		AssertThat(ledger.Available(TeamA)).IsEqual(20);
	}

	[TestCase]
	public void InvalidRegistrationsChangeNothing()
	{
		var ledger = new PopulationLedger();
		var changes = 0;
		ledger.Changed += _ => changes++;
		AssertThat(ledger.Add(EntityId.Invalid, TeamA, 10, 0)).IsFalse();
		AssertThat(ledger.Add(Id(1), -1, 10, 0)).IsFalse();
		AssertThat(ledger.Add(Id(1), TeamA, -1, 0)).IsFalse();
		AssertThat(ledger.Add(Id(1), TeamA, 0, -1)).IsFalse();
		AssertThat(ledger.Add(Id(1), TeamA, 10, 0)).IsTrue();
		AssertThat(ledger.Add(Id(1), TeamA, 10, 0)).IsFalse();
		AssertThat(ledger.Remove(Id(9))).IsFalse();
		AssertThat(ledger.Capacity(TeamA)).IsEqual(10);
		AssertThat(changes).IsEqual(1);
		AssertThat(ledger.TryReserve(TeamA, -1)).IsFalse();
		AssertThat(ledger.TryReserve(-1, 1)).IsFalse();
	}

	[TestCase]
	public void ProviderDyingDropsCapacityButKeepsTheUnits()
	{
		var ledger = new PopulationLedger();
		var changes = new List<PopulationChanged>();
		ledger.Changed += changes.Add;
		ledger.Add(Id(1), TeamA, provides: 10, costs: 0);
		ledger.Add(Id(2), TeamA, provides: 0, costs: 8);
		AssertThat(ledger.Remove(Id(1))).IsTrue();
		AssertThat(ledger.Capacity(TeamA)).IsEqual(0);
		AssertThat(ledger.Used(TeamA)).IsEqual(8);
		AssertThat(ledger.Available(TeamA)).IsEqual(-8);
		AssertThat(ledger.CanAfford(TeamA, 1)).IsFalse();
		AssertThat(ledger.CanAfford(TeamA, 0)).IsTrue();
		AssertThat(changes[^1]).IsEqual(new PopulationChanged(TeamA, 8, 0));
		// The unit dying frees its population.
		ledger.Remove(Id(2));
		AssertThat(changes[^1]).IsEqual(new PopulationChanged(TeamA, 0, 0));
	}

	[TestCase]
	public void TwoTeamsAreCountedApart()
	{
		var ledger = new PopulationLedger();
		var changes = new List<PopulationChanged>();
		ledger.Changed += changes.Add;
		ledger.Add(Id(1), TeamA, provides: 10, costs: 0);
		ledger.Add(Id(2), TeamB, provides: 4, costs: 0);
		ledger.Add(Id(3), TeamB, provides: 0, costs: 4);
		AssertThat(ledger.Available(TeamA)).IsEqual(10);
		AssertThat(ledger.Available(TeamB)).IsEqual(0);
		AssertThat(ledger.TryReserve(TeamB, 1)).IsFalse();
		AssertThat(ledger.TryReserve(TeamA, 1)).IsTrue();
		AssertThat(ledger.Used(TeamA)).IsEqual(1);
		AssertThat(ledger.Used(TeamB)).IsEqual(4);
		AssertThat(changes).ContainsExactly(
			new PopulationChanged(TeamA, 0, 10),
			new PopulationChanged(TeamB, 0, 4),
			new PopulationChanged(TeamB, 4, 4),
			new PopulationChanged(TeamA, 1, 10));
	}

	[TestCase]
	public void HardMaximumCanChange()
	{
		var ledger = new PopulationLedger(hardMaximum: 5);
		var changes = new List<PopulationChanged>();
		ledger.Add(Id(1), TeamA, provides: 10, costs: 0);
		ledger.Changed += changes.Add;
		AssertThat(ledger.SetHardMaximum(-1)).IsFalse();
		AssertThat(ledger.SetHardMaximum(8)).IsTrue();
		AssertThat(ledger.Capacity(TeamA)).IsEqual(8);
		AssertThat(ledger.SetHardMaximum(20)).IsTrue();
		AssertThat(ledger.Capacity(TeamA)).IsEqual(10);
		AssertThat(ledger.SetHardMaximum(30)).IsTrue();  // capacity unchanged: no event
		AssertThat(changes).ContainsExactly(new PopulationChanged(TeamA, 0, 8), new PopulationChanged(TeamA, 0, 10));
	}

	[TestCase]
	public void QueueingIsNotCheckedOnlyStartingIs()
	{
		var ledger = new PopulationLedger();
		ledger.Add(Id(1), TeamA, provides: 1, costs: 0);
		var (queue, events) = Queue(ledger);
		AssertThat(queue.Enqueue(Unit(1))).IsEqual(EnqueueStatus.Accepted);
		AssertThat(queue.Enqueue(Unit(2))).IsEqual(EnqueueStatus.Accepted);
		AssertThat(queue.Enqueue(Unit(3))).IsEqual(EnqueueStatus.Accepted);
		AssertThat(queue.Count).IsEqual(3);
		AssertThat(queue.Status).IsEqual(ProductionStatus.Producing);
		AssertThat(ledger.Reserved(TeamA)).IsEqual(1);
		AssertThat(Kinds(events)).ContainsExactly(
			ProductionEventKind.Queued, ProductionEventKind.Started, ProductionEventKind.Queued, ProductionEventKind.Queued);
		AssertThat(queue.Enqueue(Unit(4, population: -1))).IsEqual(EnqueueStatus.InvalidItem);
	}

	[TestCase]
	public void BlockedQueueHoldsAndResumesWhenCapacityFrees()
	{
		var ledger = new PopulationLedger();
		ledger.Add(Id(1), TeamA, provides: 2, costs: 0);
		ledger.Add(Id(2), TeamA, provides: 0, costs: 2);
		var (queue, events) = Queue(ledger);
		queue.Enqueue(Unit(1, seconds: 1, population: 1));
		AssertThat(queue.Status).IsEqual(ProductionStatus.PopulationBlocked);
		AssertThat(queue.IsProducing).IsFalse();
		AssertThat(queue.Count).IsEqual(1);
		// Held, not failed: time does not count and Blocked fires once.
		AssertThat(queue.Advance(5)).IsEqual(0);
		queue.Advance(5);
		AssertThat(queue.Progress).IsEqual(0.0);
		AssertThat(Kinds(events)).ContainsExactly(ProductionEventKind.Queued, ProductionEventKind.Blocked);
		AssertThat(ledger.Reserved(TeamA)).IsEqual(0);

		// A unit dies: the next advance starts the item and runs it.
		ledger.Remove(Id(2));
		events.Clear();
		AssertThat(queue.Advance(0.5)).IsEqual(0);
		AssertThat(queue.Status).IsEqual(ProductionStatus.Producing);
		AssertThat(ledger.Reserved(TeamA)).IsEqual(1);
		AssertThat(queue.Progress).IsEqual(0.5);
		AssertThat(Kinds(events)).ContainsExactly(ProductionEventKind.Started, ProductionEventKind.Progress);
	}

	[TestCase]
	public void CompletionHandsTheReservationToTheSpawnedUnit()
	{
		var ledger = new PopulationLedger();
		ledger.Add(Id(1), TeamA, provides: 1, costs: 0);
		var used = new List<int>();
		var queue = new ProductionQueue(Barracks, null, (in ProductionEvent e) =>
		{
			if (e.Kind == ProductionEventKind.Completed)
			{
				// The listener spawns the unit: its cost takes the place of the released reservation.
				used.Add(ledger.Used(TeamA));
				ledger.Add(Id(100 + (uint)e.Item.Handle), TeamA, 0, e.Item.Population);
			}
		}, ledger, TeamA);
		queue.Enqueue(Unit(1));
		queue.Enqueue(Unit(2));
		AssertThat(queue.Advance(1)).IsEqual(1);
		AssertThat(used).ContainsExactly(0);
		AssertThat(ledger.Used(TeamA)).IsEqual(1);
		AssertThat(ledger.Reserved(TeamA)).IsEqual(0);
		// The second unit no longer fits.
		AssertThat(queue.Status).IsEqual(ProductionStatus.PopulationBlocked);
		AssertThat(queue.Count).IsEqual(1);
	}

	[TestCase]
	public void CancelReleasesAndTheNextItemStarts()
	{
		var ledger = new PopulationLedger();
		ledger.Add(Id(1), TeamA, provides: 3, costs: 0);
		var (queue, events) = Queue(ledger);
		queue.Enqueue(Unit(1, population: 3));
		queue.Enqueue(Unit(2, population: 2));
		AssertThat(ledger.Used(TeamA)).IsEqual(3);
		queue.Advance(0.5);
		events.Clear();
		AssertThat(queue.Cancel(0).Cancelled).IsTrue();
		AssertThat(ledger.Reserved(TeamA)).IsEqual(2);
		AssertThat(queue[0].Handle).IsEqual(2);
		AssertThat(queue.Progress).IsEqual(0.0);
		AssertThat(Kinds(events)).ContainsExactly(ProductionEventKind.Started);
		queue.Clear();
		AssertThat(ledger.Used(TeamA)).IsEqual(0);
		AssertThat(queue.Status).IsEqual(ProductionStatus.Idle);
	}

	[TestCase]
	public void CancellingABlockedOrQueuedItemReleasesNothing()
	{
		var ledger = new PopulationLedger();
		ledger.Add(Id(1), TeamA, provides: 1, costs: 0);
		var (other, _) = Queue(ledger);
		other.Enqueue(Unit(9));  // holds the only slot
		var (queue, events) = Queue(ledger);
		queue.Enqueue(Unit(1));
		queue.Enqueue(Unit(2));
		AssertThat(queue.Status).IsEqual(ProductionStatus.PopulationBlocked);
		queue.Cancel(1);
		queue.Cancel(0);
		AssertThat(ledger.Reserved(TeamA)).IsEqual(1);
		AssertThat(other.ReservedPopulation).IsEqual(1);
		AssertThat(queue.Status).IsEqual(ProductionStatus.Idle);
		// A new head that is blocked is a new hold: Blocked fires again.
		events.Clear();
		queue.Enqueue(Unit(3));
		AssertThat(Kinds(events)).ContainsExactly(ProductionEventKind.Queued, ProductionEventKind.Blocked);
	}

	[TestCase]
	public void ZeroPopulationItemsNeverWait()
	{
		var ledger = new PopulationLedger();
		var (queue, _) = Queue(ledger);
		queue.Enqueue(Unit(1, population: 0));
		AssertThat(queue.Status).IsEqual(ProductionStatus.Producing);
		AssertThat(queue.Advance(1)).IsEqual(1);
	}

	[TestCase]
	public void ProductionSystemBlocksPerTeamAndUnregisterReleases()
	{
		var ledger = new PopulationLedger();
		var events = new List<ProductionEvent>();
		var system = new ProductionSystem(0.5, (in ProductionEvent e) => events.Add(e), ledger);
		ledger.Add(Id(1), TeamA, provides: 1, costs: 0);
		var barracksA = new EntityId(10, 1);
		var barracksB = new EntityId(11, 1);
		var a = system.Register(barracksA, null, TeamA)!;
		var b = system.Register(barracksB, null, TeamB)!;
		a.Enqueue(Unit(1, seconds: 1));
		b.Enqueue(Unit(2, seconds: 1));
		AssertThat(a.Status).IsEqual(ProductionStatus.Producing);
		AssertThat(b.Status).IsEqual(ProductionStatus.PopulationBlocked);

		// Team B builds a house: its barracks resumes on the next step, team A is unaffected.
		ledger.Add(Id(2), TeamB, provides: 5, costs: 0);
		system.Step();
		AssertThat(b.Status).IsEqual(ProductionStatus.Producing);
		AssertThat(ledger.Used(TeamA)).IsEqual(1);
		AssertThat(ledger.Used(TeamB)).IsEqual(1);

		// Barracks A is destroyed: the population its item held comes back.
		AssertThat(system.Unregister(barracksA)).IsTrue();
		AssertThat(ledger.Used(TeamA)).IsEqual(0);
		AssertThat(system.Step()).IsEqual(1);
		AssertThat(events[^1].Kind).IsEqual(ProductionEventKind.Completed);
		AssertThat(events[^1].Producer).IsEqual(barracksB);
	}

	[TestCase]
	public void WithoutALedgerPopulationIsIgnored()
	{
		var queue = new ProductionQueue(Barracks);
		queue.Enqueue(Unit(1, population: 50));
		AssertThat(queue.Status).IsEqual(ProductionStatus.Producing);
		AssertThat(queue.ReservedPopulation).IsEqual(0);
		AssertThat(queue.Advance(1)).IsEqual(1);
	}
}
