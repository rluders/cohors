namespace Cohors.Tests;

using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Navigation.Grid;
using Cohors.Simulation;
using static GdUnit4.Assertions;

/// <summary>M8-02: per-unit order queues in the simulation (append, replace, interrupt, stop, failure, events, determinism).</summary>
[TestSuite]
public class OrderQueueTest
{
	private static readonly Vec2 Start = new(0f, 0f);
	private static readonly Vec2 A = new(6f, 0f);
	private static readonly Vec2 B = new(6f, 6f);
	private static readonly Vec2 C = new(0f, 6f);

	private static List<OrderEvent> Events(SimulationWorld world)
	{
		var events = new List<OrderEvent>();
		world.DrainOrderEvents(events);
		return events;
	}

	private static List<OrderInfo> Orders(SimulationWorld world, EntityId id)
	{
		var orders = new List<OrderInfo>();
		AssertThat(world.TryGetOrders(id, orders)).IsTrue();
		return orders;
	}

	private static void Run(SimulationWorld world, int steps)
	{
		for (var i = 0; i < steps; i++)
		{
			world.Step();
		}
	}

	private static (SimulationWorld World, EntityId Id) One(SimulationConfig? config = null)
	{
		var world = new SimulationWorld(config);
		return (world, world.CreateUnits(new[] { Start })[0]);
	}

	[TestCase]
	public void ReplaceKeepsTheImmediateOrderBehaviour()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.Move(id, A), SimCommand.Move(id, B) });
		world.Step();
		var orders = Orders(world, id);
		AssertThat(orders.Count).IsEqual(1);
		AssertThat(orders[0].Target == B).IsTrue();
		AssertThat(orders[0].State).IsEqual(OrderState.Active);
		Run(world, 400);
		AssertThat((world.GetSnapshot().Positions[0] - B).Length < 1f).IsTrue();
		AssertThat(Orders(world, id).Count).IsEqual(0);
	}

	[TestCase]
	public void AppendedOrdersRunInSequenceAcrossTicks()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.Move(id, A), SimCommand.Move(id, B, OrderPolicy.Append), SimCommand.Move(id, C, OrderPolicy.Append) });
		world.Step();
		var orders = Orders(world, id);
		AssertThat(orders.Select(o => o.State).ToArray()).IsEqual(new[] { OrderState.Active, OrderState.Queued, OrderState.Queued });
		AssertThat(orders.Select(o => o.Target).ToArray()).IsEqual(new[] { A, B, C });
		var started = new List<Vec2>();
		var completed = new List<ulong>();
		var all = Events(world);
		for (var i = 0; i < 900 && completed.Count < 3; i++)
		{
			world.Step();
			all.AddRange(Events(world));
			completed = all.Where(e => e.Kind == OrderEventKind.Completed).Select(e => e.OrderId).ToList();
		}
		AssertThat(completed.ToArray()).IsEqual(new ulong[] { 1, 2, 3 });
		var order = all.Where(e => e.Kind is OrderEventKind.Started or OrderEventKind.Completed).Select(e => (e.Kind, e.OrderId)).ToArray();
		AssertThat(order).IsEqual(new[]
		{
			(OrderEventKind.Started, 1UL), (OrderEventKind.Completed, 1UL), (OrderEventKind.Started, 2UL),
			(OrderEventKind.Completed, 2UL), (OrderEventKind.Started, 3UL), (OrderEventKind.Completed, 3UL),
		});
		AssertThat((world.GetSnapshot().Positions[0] - C).Length < 1f).IsTrue();
		AssertThat(started.Count).IsEqual(0);
	}

	[TestCase]
	public void AppendToAnIdleUnitStartsAtOnce()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.Move(id, A, OrderPolicy.Append) });
		world.Step();
		AssertThat(Orders(world, id).Single().State).IsEqual(OrderState.Active);
		AssertThat(Events(world).Select(e => e.Kind).ToArray()).IsEqual(new[] { OrderEventKind.Started });
	}

	[TestCase]
	public void ReplaceCancelsActiveAndPendingOrders()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.Move(id, A), SimCommand.Move(id, B, OrderPolicy.Append) });
		world.Step();
		Events(world);
		world.SubmitCommands(new[] { SimCommand.Move(id, C) });
		world.Step();
		var events = Events(world);
		AssertThat(events.Where(e => e.Kind == OrderEventKind.Cancelled).Select(e => (e.OrderId, e.Reason)).ToArray())
			.IsEqual(new[] { (1UL, OrderReasons.Replaced), (2UL, OrderReasons.Replaced) });
		AssertThat(Orders(world, id).Select(o => o.Target).ToArray()).IsEqual(new[] { C });
	}

	[TestCase]
	public void InterruptCancelsOnlyTheActiveOrderAndKeepsThePendingOnes()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.Move(id, A), SimCommand.Move(id, B, OrderPolicy.Append), SimCommand.Move(id, C, OrderPolicy.Interrupt) });
		world.Step();
		var events = Events(world);
		AssertThat(events.Where(e => e.Kind == OrderEventKind.Cancelled).Select(e => (e.OrderId, e.Reason)).ToArray())
			.IsEqual(new[] { (1UL, OrderReasons.Interrupted) });
		var orders = Orders(world, id);
		AssertThat(orders.Select(o => o.Target).ToArray()).IsEqual(new[] { C, B });
		AssertThat(orders.Select(o => o.State).ToArray()).IsEqual(new[] { OrderState.Active, OrderState.Queued });
	}

	[TestCase]
	public void StopCancelsEverythingAndStopsTheUnit()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.Move(id, A), SimCommand.Move(id, B, OrderPolicy.Append) });
		Run(world, 3);
		Events(world);
		world.SubmitCommands(new[] { SimCommand.Stop(id) });
		world.Step();
		AssertThat(Events(world).Select(e => (e.Kind, e.Reason)).ToArray())
			.IsEqual(new[] { (OrderEventKind.Cancelled, OrderReasons.Stopped), (OrderEventKind.Cancelled, OrderReasons.Stopped) });
		AssertThat(Orders(world, id).Count).IsEqual(0);
		Run(world, 100);
		AssertThat(world.GetSnapshot().Velocities[0].Length < 0.01f).IsTrue();
		AssertThat(Events(world).Count).IsEqual(0);
	}

	[TestCase]
	public void AFullQueueRejectsTheAppendWholeAndDropsNothing()
	{
		var (world, id) = One(new SimulationConfig { MaxQueuedOrders = 2 });
		var commands = new List<SimCommand> { SimCommand.Move(id, A) };
		commands.AddRange(Enumerable.Repeat(SimCommand.Move(id, B, OrderPolicy.Append), 3));
		world.SubmitCommands(commands.ToArray());
		world.Step();
		AssertThat(Orders(world, id).Count).IsEqual(3);
		AssertThat(world.RejectedCommands).IsEqual(1L);
		var rejected = Events(world).Single(e => e.Kind == OrderEventKind.Rejected);
		AssertThat(rejected.Reason).IsEqual(OrderReasons.QueueFull);
		AssertThat(rejected.OrderId).IsEqual(0UL);
	}

	[TestCase]
	public void AStaleRecipientIsRejectedWithoutAffectingTheRestOfAGroup()
	{
		var world = new SimulationWorld();
		var ids = world.CreateUnits(new[] { Start, new Vec2(0f, 2f) });
		var stale = new EntityId(ids[0].Index, ids[0].Generation + 1);
		world.SubmitCommands(new[] { SimCommand.Move(new[] { stale, ids[1] }, A, OrderPolicy.Append) });
		world.Step();
		AssertThat(world.RejectedCommands).IsEqual(1L);
		AssertThat(Orders(world, ids[1]).Count).IsEqual(1);
		var events = Events(world);
		AssertThat(events.Select(e => (e.Kind, e.Reason)).ToArray())
			.IsEqual(new[] { (OrderEventKind.Rejected, OrderReasons.StaleRecipient), (OrderEventKind.Started, "") });
		AssertThat(events[0].Entity == stale).IsTrue();
	}

	private static SimulationConfig BlockedTarget(OrderFailurePolicy policy)
	{
		var nav = new NavigationWorld(20, 20, 1f, 8);
		nav.SetBlocked(new CellCoord(15, 5), true);
		return new SimulationConfig { Navigation = nav, OrderFailure = policy };
	}

	[TestCase]
	public void AnUnroutableOrderFailsAndTheNextOneStartsUnderSkipFailed()
	{
		var world = new SimulationWorld(BlockedTarget(OrderFailurePolicy.SkipFailed));
		var id = world.CreateUnits(new[] { new Vec2(2.5f, 5.5f) })[0];
		world.SubmitCommands(new[] { SimCommand.Move(id, new Vec2(15.5f, 5.5f)), SimCommand.Move(id, new Vec2(5.5f, 5.5f), OrderPolicy.Append) });
		Run(world, 300);
		var events = Events(world);
		AssertThat(events.Where(e => e.Kind != OrderEventKind.Queued).Select(e => (e.Kind, e.OrderId, e.Reason)).ToArray()).IsEqual(new[]
		{
			(OrderEventKind.Started, 1UL, ""), (OrderEventKind.Failed, 1UL, OrderReasons.Unroutable),
			(OrderEventKind.Started, 2UL, ""), (OrderEventKind.Completed, 2UL, ""),
		});
	}

	[TestCase]
	public void AnUnroutableOrderCancelsThePendingOnesUnderStopQueue()
	{
		var world = new SimulationWorld(BlockedTarget(OrderFailurePolicy.StopQueue));
		var id = world.CreateUnits(new[] { new Vec2(2.5f, 5.5f) })[0];
		world.SubmitCommands(new[] { SimCommand.Move(id, new Vec2(15.5f, 5.5f)), SimCommand.Move(id, new Vec2(5.5f, 5.5f), OrderPolicy.Append) });
		Run(world, 100);
		var events = Events(world);
		AssertThat(events.Where(e => e.Kind is OrderEventKind.Failed or OrderEventKind.Cancelled).Select(e => (e.Kind, e.OrderId, e.Reason)).ToArray())
			.IsEqual(new[] { (OrderEventKind.Failed, 1UL, OrderReasons.Unroutable), (OrderEventKind.Cancelled, 2UL, OrderReasons.QueueStopped) });
		AssertThat(Orders(world, id).Count).IsEqual(0);
	}

	[TestCase]
	public void AGroupBatchGivesEveryRecipientItsOwnQueueInRecipientOrder()
	{
		var world = new SimulationWorld();
		var ids = world.CreateUnits(new[] { Start, new Vec2(0f, 2f), new Vec2(0f, 4f) });
		world.SubmitCommands(new[] { SimCommand.Move(ids, A), SimCommand.Move(ids, B, OrderPolicy.Append) });
		world.Step();
		foreach (var id in ids)
		{
			AssertThat(Orders(world, id).Select(o => o.Target).ToArray()).IsEqual(new[] { A, B });
		}
		var started = Events(world).Where(e => e.Kind == OrderEventKind.Started).Select(e => (e.Entity, e.OrderId, e.Sequence)).ToArray();
		AssertThat(started).IsEqual(new[] { (ids[0], 1UL, 0UL), (ids[1], 2UL, 0UL), (ids[2], 3UL, 0UL) });
	}

	private static ulong[] ReplayHashes()
	{
		var world = new SimulationWorld(new SimulationConfig { Seed = 7 });
		var ids = world.CreateUnits(new[] { Start, new Vec2(0f, 2f), new Vec2(0f, 4f) });
		var hashes = new List<ulong>();
		for (var t = 0; t < 400; t++)
		{
			if (t == 0)
			{
				world.SubmitCommands(new[] { SimCommand.Move(ids, A), SimCommand.Wander(ids[1], B, 2f, OrderPolicy.Append), SimCommand.Move(ids[2], C, OrderPolicy.Append) });
			}
			if (t == 20)
			{
				world.SubmitCommands(new[] { SimCommand.Move(ids[0], C, OrderPolicy.Interrupt), SimCommand.Stop(ids[2]) });
			}
			world.Step();
			hashes.Add(world.ComputeStateHash());
		}
		return hashes.ToArray();
	}

	[TestCase]
	public void TheSameCommandsGiveTheSameRunAndTheSameEvents()
	{
		AssertThat(ReplayHashes()).IsEqual(ReplayHashes());
	}

	[TestCase]
	public void TheCommandLogKeepsThePolicy()
	{
		var id = new EntityId(1, 1);
		var log = new CommandLog();
		log.Record(0, new[] { SimCommand.Move(id, A, OrderPolicy.Interrupt) });
		var parsed = CommandLog.Parse(log.Serialize());
		AssertThat(parsed.Batches[0].Commands[0].Policy).IsEqual(OrderPolicy.Interrupt);
	}

	[TestCase]
	public void AnUndefinedPolicyIsRejected()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { new SimCommand(SimCommandKind.Move, new[] { id }, A, 0f, (OrderPolicy)9) });
		world.Step();
		AssertThat(world.RejectedCommands).IsEqual(1L);
		AssertThat(Events(world).Single().Reason).IsEqual(OrderReasons.InvalidOrder);
		AssertThat(Orders(world, id).Count).IsEqual(0);
	}

	[TestCase]
	public void UndrainedEventsAreCappedKeepingTheLatest()
	{
		var (world, id) = One(new SimulationConfig { MaxBufferedOrderEvents = 3 });
		world.SubmitCommands(new[] { SimCommand.Move(id, A), SimCommand.Move(id, B), SimCommand.Move(id, C) });
		world.Step();
		// Started 1, then Cancelled 1 + Started 2, then Cancelled 2 + Started 3: five events, the last three kept.
		var events = Events(world);
		AssertThat(events.Select(e => (e.Kind, e.OrderId)).ToArray())
			.IsEqual(new[] { (OrderEventKind.Started, 2UL), (OrderEventKind.Cancelled, 2UL), (OrderEventKind.Started, 3UL) });
		AssertThat(world.DroppedOrderEvents).IsEqual(2L);
	}
}
