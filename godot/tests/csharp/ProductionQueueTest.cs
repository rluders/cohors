namespace Cohors.Tests;

using System.Collections.Generic;
using GdUnit4;
using Cohors.Core;
using Cohors.Production;
using static GdUnit4.Assertions;

/// <summary>M6-05: ProductionQueue and ProductionSystem (C-18, E-06).</summary>
[TestSuite]
public class ProductionQueueTest
{
	private const double Step = 1.0 / 30.0;
	private static readonly EntityId Building = new(7, 1);

	private static (ProductionQueue Queue, List<ProductionEvent> Events) Make(ProductionPolicy? policy = null)
	{
		var events = new List<ProductionEvent>();
		return (new ProductionQueue(Building, policy, (in ProductionEvent e) => events.Add(e)), events);
	}

	private static ProductionItem Item(int handle, double seconds, long cost = 0) => new(handle, "unit", seconds, cost);

	private static List<ProductionEventKind> Kinds(List<ProductionEvent> events)
	{
		var kinds = new List<ProductionEventKind>();
		foreach (var e in events) { kinds.Add(e.Kind); }
		return kinds;
	}

	private static int Count(List<ProductionEvent> events, ProductionEventKind kind)
	{
		var n = 0;
		foreach (var e in events) { if (e.Kind == kind) { n++; } }
		return n;
	}

	[TestCase]
	public void QueueOrderIsPreserved()
	{
		var (queue, events) = Make();
		queue.Enqueue(Item(1, 1));
		queue.Enqueue(Item(2, 1));
		queue.Enqueue(Item(3, 1));
		AssertThat(queue.Count).IsEqual(3);
		AssertThat(queue[0].Handle).IsEqual(1);
		AssertThat(queue[2].Handle).IsEqual(3);
		var completed = new List<int>();
		queue.Advance(10);
		foreach (var e in events) { if (e.Kind == ProductionEventKind.Completed) { completed.Add(e.Item.Handle); } }
		AssertThat(completed).ContainsExactly(1, 2, 3);
	}

	[TestCase]
	public void FullQueueRejectsAndDoesNotChange()
	{
		var (queue, events) = Make(new ProductionPolicy { MaxQueueSize = 2 });
		AssertThat(queue.Enqueue(Item(1, 1))).IsEqual(EnqueueStatus.Accepted);
		AssertThat(queue.Enqueue(Item(2, 1))).IsEqual(EnqueueStatus.Accepted);
		var before = events.Count;
		AssertThat(queue.Enqueue(Item(3, 1))).IsEqual(EnqueueStatus.Full);
		AssertThat(queue.Count).IsEqual(2);
		AssertThat(events.Count).IsEqual(before);
	}

	[TestCase]
	public void InvalidItemsAreRejected()
	{
		var (queue, _) = Make();
		AssertThat(queue.Enqueue(Item(1, -1))).IsEqual(EnqueueStatus.InvalidItem);
		AssertThat(queue.Enqueue(Item(1, double.NaN))).IsEqual(EnqueueStatus.InvalidItem);
		AssertThat(queue.Enqueue(Item(1, 1, -5))).IsEqual(EnqueueStatus.InvalidItem);
		AssertThat(queue.IsEmpty).IsTrue();
	}

	[TestCase]
	public void FirstItemStartsOnEnqueueAndLaterOnesWait()
	{
		var (queue, events) = Make();
		queue.Enqueue(Item(1, 1));
		queue.Enqueue(Item(2, 1));
		AssertThat(Kinds(events)).ContainsExactly(
			ProductionEventKind.Queued, ProductionEventKind.Started, ProductionEventKind.Queued);
	}

	[TestCase]
	public void ProgressIsMonotonicAndCappedAtOne()
	{
		var (queue, events) = Make();
		queue.Enqueue(Item(1, 1));
		for (var i = 0; i < 40; i++) { queue.Advance(Step); }
		var last = 0.0;
		foreach (var e in events)
		{
			if (e.Kind != ProductionEventKind.Progress) { continue; }
			AssertThat(e.Progress > last).IsTrue();
			AssertThat(e.Progress <= 1.0).IsTrue();
			last = e.Progress;
		}
		AssertThat(last).IsEqual(1.0);
	}

	[TestCase]
	public void OneSecondItemCompletesOnThe30thTick()
	{
		var (queue, events) = Make();
		queue.Enqueue(Item(1, 1));
		for (var i = 0; i < 29; i++) { queue.Advance(Step); }
		AssertThat(Count(events, ProductionEventKind.Completed)).IsEqual(0);
		AssertThat(queue.Progress < 1.0).IsTrue();
		queue.Advance(Step);
		AssertThat(Count(events, ProductionEventKind.Completed)).IsEqual(1);
		AssertThat(queue.IsEmpty).IsTrue();
	}

	[TestCase]
	public void CompletionFiresOnceAndStartsTheNextItem()
	{
		var (queue, events) = Make();
		queue.Enqueue(Item(1, 1));
		queue.Enqueue(Item(2, 1));
		events.Clear();
		queue.Advance(1.0);
		AssertThat(Kinds(events)).ContainsExactly(
			ProductionEventKind.Progress, ProductionEventKind.Completed, ProductionEventKind.Started);
		AssertThat(events[2].Item.Handle).IsEqual(2);
		queue.Advance(0.0);
		AssertThat(Count(events, ProductionEventKind.Completed)).IsEqual(1);
		AssertThat(queue.Progress).IsEqual(0.0);
	}

	[TestCase]
	public void LeftoverTimeCarriesIntoTheNextItem()
	{
		var (queue, _) = Make();
		queue.Enqueue(Item(1, 1));
		queue.Enqueue(Item(2, 1));
		AssertThat(queue.Advance(1.5)).IsEqual(1);
		AssertThat(queue.Progress).IsEqual(0.5);
	}

	[TestCase]
	public void PerItemDurationsAreHonoured()
	{
		var (queue, events) = Make();
		queue.Enqueue(Item(1, 2));
		queue.Enqueue(Item(2, 0.5));
		queue.Advance(1.0);
		AssertThat(Count(events, ProductionEventKind.Completed)).IsEqual(0);
		queue.Advance(1.0);
		AssertThat(Count(events, ProductionEventKind.Completed)).IsEqual(1);
		queue.Advance(0.5);
		AssertThat(Count(events, ProductionEventKind.Completed)).IsEqual(2);
	}

	[TestCase]
	public void ZeroDurationCompletesOnTheNextAdvance()
	{
		var (queue, events) = Make();
		queue.Enqueue(Item(1, 0));
		AssertThat(Count(events, ProductionEventKind.Completed)).IsEqual(0);
		queue.Advance(Step);
		AssertThat(Count(events, ProductionEventKind.Completed)).IsEqual(1);
	}

	[TestCase]
	public void EmptyQueueAdvancesWithoutEvents()
	{
		var (queue, events) = Make();
		AssertThat(queue.Advance(1)).IsEqual(0);
		AssertThat(queue.Cancel().Cancelled).IsFalse();
		AssertThat(queue.Progress).IsEqual(0.0);
		AssertThat(events.Count).IsEqual(0);
	}

	[TestCase]
	public void NonPositiveAdvanceDoesNothing()
	{
		var (queue, events) = Make();
		queue.Enqueue(Item(1, 1));
		events.Clear();
		queue.Advance(0);
		queue.Advance(-1);
		queue.Advance(double.NaN);
		AssertThat(events.Count).IsEqual(0);
		AssertThat(queue.Elapsed).IsEqual(0.0);
	}

	[TestCase]
	public void CancelRefundsNothingByDefault()
	{
		var (queue, _) = Make();
		queue.Enqueue(Item(1, 1, cost: 100));
		var result = queue.Cancel();
		AssertThat(result.Cancelled).IsTrue();
		AssertThat(result.RefundAmount).IsEqual(0L);
		AssertThat(queue.IsEmpty).IsTrue();
	}

	[TestCase]
	public void CancelRefundsThePolicyFraction()
	{
		var (queue, _) = Make(new ProductionPolicy { CancelRefundFraction = 0.5 });
		queue.Enqueue(Item(1, 1, cost: 101));
		AssertThat(queue.Cancel().RefundAmount).IsEqual(50L);
	}

	[TestCase]
	public void CancellingTheActiveItemStartsTheNextFromZero()
	{
		var (queue, events) = Make();
		queue.Enqueue(Item(1, 1));
		queue.Enqueue(Item(2, 1));
		queue.Advance(0.5);
		events.Clear();
		queue.Cancel();
		AssertThat(Kinds(events)).ContainsExactly(ProductionEventKind.Started);
		AssertThat(queue[0].Handle).IsEqual(2);
		AssertThat(queue.Progress).IsEqual(0.0);
	}

	[TestCase]
	public void CancellingAWaitingItemKeepsTheActiveProgress()
	{
		var (queue, _) = Make();
		queue.Enqueue(Item(1, 1));
		queue.Enqueue(Item(2, 1));
		queue.Advance(0.5);
		AssertThat(queue.Cancel(1).Cancelled).IsTrue();
		AssertThat(queue.Progress).IsEqual(0.5);
		AssertThat(queue.Cancel(5).Cancelled).IsFalse();
	}

	[TestCase]
	public void ClearEmptiesTheQueue()
	{
		var (queue, _) = Make();
		queue.Enqueue(Item(1, 1));
		queue.Enqueue(Item(2, 1));
		queue.Clear();
		AssertThat(queue.IsEmpty).IsTrue();
	}

	[TestCase]
	public void InvalidPolicyThrows()
	{
		AssertThrown(() => new ProductionQueue(Building, new ProductionPolicy { MaxQueueSize = 0 }))
			.IsInstanceOf<System.ArgumentException>();
		AssertThrown(() => new ProductionQueue(Building, new ProductionPolicy { CancelRefundFraction = 2 }))
			.IsInstanceOf<System.ArgumentException>();
	}

	[TestCase]
	public void SimulationBuildingFollowsTheSameRulesAsAStandaloneQueue()
	{
		var systemEvents = new List<ProductionEvent>();
		var system = new ProductionSystem(Step, (in ProductionEvent e) => systemEvents.Add(e));
		var queue = system.Register(Building)!;
		var (plain, plainEvents) = Make();
		foreach (var q in new[] { queue, plain })
		{
			q.Enqueue(Item(1, 1));
			q.Enqueue(Item(2, 0.5));
		}
		for (var i = 0; i < 60; i++)
		{
			system.Step();
			plain.Advance(Step);
		}
		AssertThat(system.Tick).IsEqual(60UL);
		AssertThat(systemEvents.Count).IsEqual(plainEvents.Count);
		for (var i = 0; i < plainEvents.Count; i++)
		{
			AssertThat(systemEvents[i]).IsEqual(plainEvents[i]);
		}
	}

	[TestCase]
	public void SystemStepsProducersInRegistrationOrderAndRejectsInvalidIds()
	{
		var events = new List<ProductionEvent>();
		var system = new ProductionSystem(Step, (in ProductionEvent e) => events.Add(e));
		AssertThat(system.Register(EntityId.Invalid)).IsNull();
		var a = system.Register(new EntityId(1, 1))!;
		var b = system.Register(new EntityId(2, 1))!;
		AssertThat(system.Register(new EntityId(1, 1))).IsSame(a);
		b.Enqueue(Item(1, Step));
		a.Enqueue(Item(2, Step));
		events.Clear();
		AssertThat(system.Step()).IsEqual(2);
		AssertThat(events[1].Producer).IsEqual(new EntityId(1, 1));
		AssertThat(system.Unregister(new EntityId(1, 1))).IsTrue();
		AssertThat(system.ProducerCount).IsEqual(1);
	}

	/// <summary>#444: a Completed listener that queues the next item starts it once, so its population is reserved once.</summary>
	[TestCase]
	public void ItemQueuedFromTheCompletionStartsOnceAndHoldsOneReservation()
	{
		var ledger = new Cohors.Economy.PopulationLedger();
		AssertThat(ledger.Add(new EntityId(20, 1), 0, 2, 0)).IsTrue();
		var events = new List<ProductionEvent>();
		ProductionQueue? queue = null;
		queue = new ProductionQueue(Building, null, (in ProductionEvent e) =>
		{
			events.Add(e);
			if (e.Kind == ProductionEventKind.Completed && e.Item.Handle == 1)
			{
				queue!.Enqueue(new ProductionItem(2, "unit", 1.0, 0, 1));
			}
		}, ledger, 0);
		queue.Enqueue(new ProductionItem(1, "research", 0.5, 0, 0));
		queue.Advance(0.5);
		AssertThat(Count(events, ProductionEventKind.Started)).IsEqual(2);
		AssertThat(ledger.Used(0)).IsEqual(1);
		queue.Advance(1.0);
		AssertThat(queue.IsEmpty).IsTrue();
		AssertThat(ledger.Used(0)).IsEqual(0);
	}
}
