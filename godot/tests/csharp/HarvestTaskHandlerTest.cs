namespace Cohors.Tests;

using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Economy;
using Cohors.Gameplay;
using Cohors.Tasks;
using static GdUnit4.Assertions;

/// <summary>M8-03: the harvest workflow run as a task through the task scheduler (C-23) with a test host and policy.</summary>
[TestSuite]
public class HarvestTaskHandlerTest
{
	private const string Kind = HarvestTaskHandler.DefaultKind;
	private static readonly EntityId WorkerA = new(10, 1);
	private static readonly EntityId WorkerB = new(11, 1);
	private static readonly EntityId Soldier = new(12, 1);
	private static readonly EntityId Mine1 = new(1, 1);
	private static readonly EntityId Mine2 = new(2, 1);
	private static readonly EntityId Base1 = new(20, 1);
	private static readonly EntityId Base2 = new(21, 1);

	/// <summary>Movement takes <see cref="Travel"/> range checks after an order; an order to an unreachable target fails.</summary>
	private sealed class Host : IHarvestHost
	{
		public readonly HashSet<EntityId> Dead = new();
		public readonly HashSet<EntityId> Unreachable = new();
		public readonly Dictionary<EntityId, (EntityId Target, int Left)> Trips = new();
		public int Travel;
		public int Orders;
		public bool IsAlive(EntityId entity) => !Dead.Contains(entity);
		public bool MoveTo(EntityId collector, EntityId target)
		{
			if (Unreachable.Contains(target)) { return false; }
			Orders++;
			Trips[collector] = (target, Travel);
			return true;
		}
		public bool InRange(EntityId collector, EntityId target, float range)
		{
			if (!Trips.TryGetValue(collector, out var trip) || trip.Target != target) { return false; }
			if (trip.Left <= 0) { return true; }
			Trips[collector] = (target, trip.Left - 1);
			return false;
		}
	}

	private sealed class Policy : IHarvestPolicy
	{
		public readonly List<EntityId> Nodes = new();
		public readonly Dictionary<EntityId, ResourceStock> Stocks = new();
		public readonly Dictionary<EntityId, int> Caps = new();
		public ResourceEconomy Economy = null!;
		public int Chunk = 5;
		public int MaxDeliveries = 1;

		public EntityId SelectNode(EntityId collector, string carriedType, ISet<EntityId> excluded) =>
			Nodes.FirstOrDefault(n => !excluded.Contains(n) && Economy.HasNode(n) && !Economy.IsDepleted(n));
		public string ResourceType(EntityId collector, EntityId node) =>
			Economy.TypesOf(node).FirstOrDefault(t => Economy.Remaining(node, t) > 0) ?? "";
		public int Capacity(EntityId collector) => Caps.GetValueOrDefault(collector, 10);
		public int CollectAmount(EntityId collector, EntityId node) => Chunk;
		public float InteractionRange(EntityId collector, EntityId target) => 1f;
		public EntityId[]? DropOffOrder;
		public int DropOffAsks;
		public EntityId SelectDropOff(EntityId collector, string type, ISet<EntityId> excluded)
		{
			DropOffAsks++;
			return (DropOffOrder ?? Stocks.Keys.ToArray()).FirstOrDefault(k => !excluded.Contains(k));
		}
		public ResourceStock? StockOf(EntityId dropOff, string type) => Stocks.GetValueOrDefault(dropOff);
		public bool ShouldContinue(EntityId collector, int deliveries) => deliveries < MaxDeliveries;
	}

	private sealed class Fixture
	{
		public readonly ResourceEconomy Economy = new();
		public readonly Host Host = new();
		public readonly Policy Policy = new();
		public readonly List<TaskEvent> TaskEvents = new();
		public readonly List<HarvestEvent> HarvestEvents = new();
		public readonly HarvestTaskHandler Handler;
		public readonly TaskScheduler Scheduler;
		public ulong Tick;

		public Fixture(int mine1 = 100, int mine2 = 100)
		{
			Economy.AddNode(Mine1, "gold", mine1);
			Economy.AddNode(Mine2, "gold", mine2);
			Policy.Economy = Economy;
			Policy.Nodes.Add(Mine1);
			Policy.Nodes.Add(Mine2);
			Policy.Stocks[Base1] = new ResourceStock();
			Handler = new HarvestTaskHandler(Economy, Host, Policy, HarvestEvents.Add);
			Scheduler = new TaskScheduler((in TaskEvent e) => TaskEvents.Add(e), Host.IsAlive);
			Scheduler.RegisterHandler(Kind, Handler);
		}

		public TaskId Harvest(EntityId node, EntityId owner = default, InterruptPolicy onInterrupt = InterruptPolicy.Resume) =>
			Scheduler.Submit(new TaskRequest(Kind, node.IsValid ? node.ToGodot() : -1, 0, node, owner, onInterrupt));

		public void Step(int n = 1)
		{
			for (var i = 0; i < n; i++) { Scheduler.Step(++Tick, 1.0 / 30.0); }
		}

		public void RunUntilDone(TaskId task, int max = 500)
		{
			for (var i = 0; i < max && !Scheduler.TryGetResult(task, out _); i++) { Step(); }
		}

		public TaskResult Result(TaskId task)
		{
			AssertThat(Scheduler.TryGetResult(task, out var r)).IsTrue();
			return r;
		}

		public int Stocked => Policy.Stocks[Base1].Amount("gold");

		/// <summary>Node loss equals what is carried plus what reached the stock.</summary>
		public void AssertConserved(int startTotal, params EntityId[] collectors)
		{
			var carried = collectors.Sum(c => Handler.Carried(c));
			AssertThat(Economy.Remaining(Mine1) + Economy.Remaining(Mine2) + carried + Stocked).IsEqual(startTotal);
		}
	}

	[TestCase]
	public void TwoCollectorsCompleteTheLoopAsTasks()
	{
		var f = new Fixture();
		f.Policy.MaxDeliveries = 2;
		f.Scheduler.AddOwner(WorkerA);
		f.Scheduler.AddOwner(WorkerB);
		var pinned = f.Harvest(Mine2, WorkerB);
		var free = f.Harvest(EntityId.Invalid, WorkerA);
		f.RunUntilDone(pinned);
		f.RunUntilDone(free);
		AssertThat(f.Result(pinned).State).IsEqual(TaskState.Completed);
		AssertThat(f.Result(pinned).Reason).IsEqual("completed");
		AssertThat(f.Result(free).State).IsEqual(TaskState.Completed);
		// The payload node is the pinned task's first target; after a delivery the policy chooses (here: Mine1 first).
		AssertThat(f.Economy.Remaining(Mine2)).IsEqual(90);
		AssertThat(f.Economy.Remaining(Mine1)).IsEqual(70);
		AssertThat(f.Stocked).IsEqual(40);
		AssertThat(f.HarvestEvents.Count(e => e.Kind == HarvestEventKind.Delivered)).IsEqual(4);
		AssertThat(f.HarvestEvents.Count(e => e.Kind == HarvestEventKind.Finished && e.Result == HarvestResult.Completed)).IsEqual(2);
		f.AssertConserved(200, WorkerA, WorkerB);
	}

	[TestCase]
	public void DepletedNodesFailTheTaskWithADocumentedReason()
	{
		var f = new Fixture(mine1: 7, mine2: 0);
		f.Policy.MaxDeliveries = 10;
		f.Scheduler.AddOwner(WorkerA);
		var task = f.Harvest(Mine1);
		f.RunUntilDone(task);
		// The partial last load is delivered before the task ends.
		AssertThat(f.Result(task).State).IsEqual(TaskState.Failed);
		AssertThat(f.Result(task).Reason).IsEqual("no_node_available");
		AssertThat(f.Stocked).IsEqual(7);
		AssertThat(f.Handler.Carried(WorkerA)).IsEqual(0);
	}

	[TestCase]
	public void UnreachableNodesFailTheTask()
	{
		var f = new Fixture();
		f.Host.Unreachable.Add(Mine1);
		f.Host.Unreachable.Add(Mine2);
		f.Scheduler.AddOwner(WorkerA);
		var task = f.Harvest(Mine1);
		f.RunUntilDone(task);
		AssertThat(f.Result(task).Reason).IsEqual("node_unreachable");
		AssertThat(f.Stocked).IsEqual(0);
		f.AssertConserved(200, WorkerA);
	}

	[TestCase]
	public void NoDropOffFailsAndTheLoadStaysWithTheCollector()
	{
		var f = new Fixture();
		f.Policy.Stocks.Clear();
		f.Scheduler.AddOwner(WorkerA);
		var task = f.Harvest(Mine1);
		f.RunUntilDone(task);
		AssertThat(f.Result(task).Reason).IsEqual("no_drop_off_available");
		AssertThat(f.Handler.Carried(WorkerA)).IsEqual(10);
		AssertThat(f.Handler.CarriedType(WorkerA)).IsEqual("gold");
		AssertThat(f.Economy.Remaining(Mine1)).IsEqual(90);
		// A drop-off appears: the next task delivers the kept load exactly once.
		f.Policy.Stocks[Base1] = new ResourceStock();
		var retry = f.Harvest(EntityId.Invalid);
		f.RunUntilDone(retry);
		AssertThat(f.Result(retry).State).IsEqual(TaskState.Completed);
		AssertThat(f.Stocked).IsEqual(10);
		AssertThat(f.Handler.Carried(WorkerA)).IsEqual(0);
	}

	[TestCase]
	public void CancellingKeepsTheLoadAndTheNextTaskDeliversItOnce()
	{
		var f = new Fixture();
		f.Host.Travel = 5;
		f.Scheduler.AddOwner(WorkerA);
		var task = f.Harvest(Mine1);
		for (var i = 0; i < 100 && f.Handler.Carried(WorkerA) < 10; i++) { f.Step(); }
		AssertThat(f.Handler.Carried(WorkerA)).IsEqual(10);
		f.Scheduler.Cancel(task, "player_order");
		f.Step(3);
		AssertThat(f.Result(task).State).IsEqual(TaskState.Cancelled);
		AssertThat(f.Handler.WorkflowOf(WorkerA)!.Result).IsEqual(HarvestResult.Cancelled);
		AssertThat(f.Handler.Carried(WorkerA)).IsEqual(10);
		AssertThat(f.Stocked).IsEqual(0);
		f.AssertConserved(200, WorkerA);
		var next = f.Harvest(EntityId.Invalid);
		f.RunUntilDone(next);
		AssertThat(f.Result(next).State).IsEqual(TaskState.Completed);
		// The kept load is delivered once (the policy stops after that delivery); nothing is duplicated.
		AssertThat(f.Stocked).IsEqual(10);
		AssertThat(f.Economy.Remaining(Mine1)).IsEqual(90);
		f.AssertConserved(200, WorkerA);
	}

	[TestCase]
	public void ANewTaskDeliversToTheDropOffThePolicyNowPicks()
	{
		var f = new Fixture();
		f.Host.Travel = 5;
		f.Policy.Stocks[Base2] = new ResourceStock();
		f.Policy.DropOffOrder = new[] { Base1, Base2 };
		f.Scheduler.AddOwner(WorkerA);
		var first = f.Harvest(Mine1, WorkerA);
		f.RunUntilDone(first);
		AssertThat(f.Result(first).State).IsEqual(TaskState.Completed);
		AssertThat(f.Stocked).IsEqual(10);
		// The game builds a nearer drop-off and orders the collector to another node.
		f.Policy.DropOffOrder = new[] { Base2, Base1 };
		var second = f.Harvest(Mine2, WorkerA);
		f.RunUntilDone(second);
		AssertThat(f.Result(second).State).IsEqual(TaskState.Completed);
		AssertThat(f.Stocked).IsEqual(10);
		AssertThat(f.Policy.Stocks[Base2].Amount("gold")).IsEqual(10);
		// Asked once per load although each walk takes several ticks.
		AssertThat(f.Policy.DropOffAsks).IsEqual(2);
	}

	[TestCase]
	public void ReassignmentToAnotherNodeKeepsThePartialLoad()
	{
		var f = new Fixture();
		f.Policy.Chunk = 3;
		f.Policy.MaxDeliveries = 1;
		f.Host.Travel = 2;
		f.Scheduler.AddOwner(WorkerA);
		var first = f.Harvest(Mine1);
		for (var i = 0; i < 100 && f.Handler.Carried(WorkerA) == 0; i++) { f.Step(); }
		AssertThat(f.Handler.Carried(WorkerA)).IsEqual(3);
		// The game reassigns the collector: cancel the old task, give it one on the other node.
		f.Scheduler.Cancel(first, "reassigned");
		var second = f.Harvest(Mine2, WorkerA);
		f.RunUntilDone(second);
		AssertThat(f.Result(second).State).IsEqual(TaskState.Completed);
		AssertThat(f.Economy.Remaining(Mine1)).IsEqual(97);
		AssertThat(f.Economy.Remaining(Mine2)).IsEqual(93);
		AssertThat(f.Stocked).IsEqual(10);
		AssertThat(f.HarvestEvents.Any(e => e.Kind == HarvestEventKind.NodeAssigned && e.Node == Mine2)).IsTrue();
		f.AssertConserved(200, WorkerA);
	}

	[TestCase]
	public void InterruptedTaskResumesWhereItWasAndMovesAgain()
	{
		var f = new Fixture();
		f.Host.Travel = 4;
		f.Scheduler.AddOwner(WorkerA);
		// No payload node: resuming cannot rely on a reassignment to ask movement again.
		var task = f.Harvest(EntityId.Invalid);
		f.Step(2);
		var ordersBefore = f.Host.Orders;
		AssertThat(ordersBefore).IsEqual(1);
		f.Scheduler.Interrupt(task, "under_attack");
		f.Step();
		AssertThat(f.Scheduler.StateOf(task)).IsEqual(TaskState.Suspended);
		f.Scheduler.Resume(task);
		f.Step();
		// Resumed: movement is asked again instead of trusting the stopped trip.
		AssertThat(f.Host.Orders).IsEqual(ordersBefore + 1);
		f.RunUntilDone(task);
		AssertThat(f.Result(task).State).IsEqual(TaskState.Completed);
		AssertThat(f.Stocked).IsEqual(10);
		f.AssertConserved(200, WorkerA);
	}

	[TestCase]
	public void ResumedTaskWithALoadHeadsBackToTheDropOffNotTheNode()
	{
		var f = new Fixture();
		f.Host.Travel = 3;
		f.Scheduler.AddOwner(WorkerA);
		var task = f.Harvest(Mine1);
		for (var i = 0; i < 100 && f.Handler.Carried(WorkerA) < 10; i++) { f.Step(); }
		f.Step();
		AssertThat(f.Handler.WorkflowOf(WorkerA)!.Phase).IsEqual(HarvestPhase.MovingToDropOff);
		f.Scheduler.Interrupt(task, "under_attack");
		f.Step();
		f.Scheduler.Resume(task);
		f.Step(2);
		AssertThat(f.Handler.WorkflowOf(WorkerA)!.Phase).IsEqual(HarvestPhase.MovingToDropOff);
		AssertThat(f.Host.Trips[WorkerA].Target).IsEqual(Base1);
		f.RunUntilDone(task);
		AssertThat(f.Result(task).State).IsEqual(TaskState.Completed);
		AssertThat(f.Stocked).IsEqual(10);
		AssertThat(f.Economy.Remaining(Mine1)).IsEqual(90);
	}

	[TestCase]
	public void CollectorWithoutCapacityIsNotEligible()
	{
		var f = new Fixture();
		f.Policy.Caps[Soldier] = 0;
		f.Scheduler.AddOwner(Soldier);
		var task = f.Harvest(Mine1);
		f.Step(5);
		AssertThat(f.Scheduler.StateOf(task)).IsEqual(TaskState.Pending);
		f.Scheduler.AddOwner(WorkerA);
		f.RunUntilDone(task);
		AssertThat(f.Result(task).Owner).IsEqual(WorkerA);
	}

	[TestCase]
	public void ForgetHandsTheLoadToTheGame()
	{
		var f = new Fixture();
		f.Policy.Stocks.Clear();
		f.Scheduler.AddOwner(WorkerA);
		var task = f.Harvest(Mine1);
		f.RunUntilDone(task);
		AssertThat(f.Handler.Forget(WorkerA, out var type)).IsEqual(10);
		AssertThat(type).IsEqual("gold");
		AssertThat(f.Handler.WorkflowOf(WorkerA)).IsNull();
		AssertThat(f.Handler.Forget(WorkerA, out _)).IsEqual(0);
	}

	[TestCase]
	public void SameCallsGiveTheSameEventStream()
	{
		string Run()
		{
			var f = new Fixture(mine1: 25, mine2: 12);
			f.Policy.MaxDeliveries = 10;
			f.Host.Travel = 1;
			f.Scheduler.AddOwner(WorkerA);
			f.Scheduler.AddOwner(WorkerB);
			var a = f.Harvest(Mine1);
			var b = f.Harvest(Mine1);
			f.RunUntilDone(a);
			f.RunUntilDone(b);
			return string.Join("|", f.HarvestEvents.Select(e => $"{e.Kind}:{e.Collector}:{e.Node}:{e.Amount}:{e.Result}"))
				+ "#" + string.Join("|", f.TaskEvents.Select(e => $"{e.Kind}:{e.Task.Value}:{e.Owner}:{e.Tick}:{e.Reason}"));
		}
		AssertThat(Run()).IsEqual(Run());
	}
}
