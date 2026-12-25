namespace Cohors.Tests;

using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Economy;
using Cohors.Gameplay;
using static GdUnit4.Assertions;

/// <summary>M8-03: the harvesting workflow over the economy (C-17) with a test host and policy.</summary>
[TestSuite]
public class HarvestWorkflowTest
{
	private static readonly EntityId WorkerA = new(10, 1);
	private static readonly EntityId WorkerB = new(11, 1);
	private static readonly EntityId Mine1 = new(1, 1);
	private static readonly EntityId Mine2 = new(2, 1);
	private static readonly EntityId Base1 = new(20, 1);
	private static readonly EntityId Base2 = new(21, 1);

	private sealed class Host : IHarvestHost
	{
		public readonly HashSet<EntityId> Dead = new();
		public readonly HashSet<EntityId> Unreachable = new();
		public readonly Dictionary<EntityId, EntityId> At = new();
		public bool IsAlive(EntityId entity) => !Dead.Contains(entity);
		public bool MoveTo(EntityId collector, EntityId target)
		{
			if (Unreachable.Contains(target)) { return false; }
			At[collector] = target; // arrives instantly; the next Step sees it in range
			return true;
		}
		public bool InRange(EntityId collector, EntityId target, float range) => At.TryGetValue(collector, out var t) && t == target;
	}

	private sealed class Policy : IHarvestPolicy
	{
		public readonly List<EntityId> Nodes = new();
		public readonly Dictionary<EntityId, ResourceStock> Stocks = new();
		public ResourceEconomy Economy = null!;
		public int Cap = 10;
		public int Chunk = 4;
		public int MaxDeliveries = 1;

		public EntityId SelectNode(EntityId collector, string carriedType, ISet<EntityId> excluded) =>
			Nodes.FirstOrDefault(n => !excluded.Contains(n) && !Economy.IsDepleted(n) && Economy.HasNode(n));
		public string? OnlyType;
		public string ResourceType(EntityId collector, EntityId node) =>
			Economy.TypesOf(node).FirstOrDefault(t => (OnlyType == null || t == OnlyType) && Economy.Remaining(node, t) > 0) ?? "";
		public int Capacity(EntityId collector) => Cap;
		public int CollectAmount(EntityId collector, EntityId node) => Chunk;
		public float InteractionRange(EntityId collector, EntityId target) => 1f;
		public EntityId SelectDropOff(EntityId collector, string type, ISet<EntityId> excluded) =>
			Stocks.Keys.FirstOrDefault(k => !excluded.Contains(k));
		public ResourceStock? StockOf(EntityId dropOff, string type) => Stocks.GetValueOrDefault(dropOff);
		public bool ShouldContinue(EntityId collector, int deliveries) => deliveries < MaxDeliveries;
	}

	private static (ResourceEconomy, Host, Policy) Make(int mine1 = 100, int mine2 = 100, int stockCap = ResourceStock.Unlimited)
	{
		var economy = new ResourceEconomy();
		economy.AddNode(Mine1, "gold", mine1);
		economy.AddNode(Mine2, "gold", mine2);
		var policy = new Policy { Economy = economy };
		policy.Nodes.Add(Mine1);
		policy.Nodes.Add(Mine2);
		policy.Stocks[Base1] = new ResourceStock(stockCap);
		return (economy, new Host(), policy);
	}

	private static void Run(HarvestWorkflow flow, int maxTicks = 200)
	{
		for (var i = 0; i < maxTicks && flow.Step(); i++) { }
	}

	[TestCase]
	public void CollectorGathersAndDeliversOneLoad()
	{
		var (economy, host, policy) = Make();
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.Completed);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(10);
		AssertThat(economy.Remaining(Mine1)).IsEqual(90);
		AssertThat(flow.Carried).IsEqual(0);
	}

	[TestCase]
	public void DrainsAMultiTypeSourceThroughExtractInto()
	{
		var (economy, host, policy) = Make();
		var mixed = new EntityId(7, 1);
		economy.AddSource(mixed, new[] { new ResourceQuantity("gold", 6), new ResourceQuantity("wood", 5) });
		policy.Nodes.Clear();
		policy.Nodes.Add(mixed);
		policy.MaxDeliveries = 10;
		var collected = new List<ResourceCollected>();
		economy.Collected += collected.Add;
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.NoNodeAvailable);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(6);
		AssertThat(policy.Stocks[Base1].Amount("wood")).IsEqual(5);
		AssertThat(economy.Remaining(mixed)).IsEqual(0);
		AssertThat(flow.Carried).IsEqual(0);
		AssertThat(collected.Sum(c => c.Amount)).IsEqual(11);
		AssertThat(collected.All(c => c.Node == mixed && c.Collector == WorkerA)).IsTrue();
	}

	[TestCase]
	public void TakesOnlyTheTypeThePolicyNames()
	{
		var (economy, host, policy) = Make();
		var mixed = new EntityId(7, 1);
		economy.AddSource(mixed, new[] { new ResourceQuantity("gold", 6), new ResourceQuantity("wood", 5) });
		policy.Nodes.Clear();
		policy.Nodes.Add(mixed);
		policy.OnlyType = "wood";
		policy.MaxDeliveries = 10;
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("wood")).IsEqual(5);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(0);
		AssertThat(economy.Remaining(mixed, "gold")).IsEqual(6);
	}

	[TestCase]
	public void RepeatsUntilThePolicyStops()
	{
		var (economy, host, policy) = Make();
		policy.MaxDeliveries = 3;
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(30);
		AssertThat(flow.Deliveries).IsEqual(3);
		AssertThat(flow.Events.Count(e => e.Kind == HarvestEventKind.Delivered)).IsEqual(3);
	}

	[TestCase]
	public void PartialLoadFromDepletedNodeIsDeliveredExactly()
	{
		var (economy, host, policy) = Make(mine1: 6, mine2: 0);
		policy.MaxDeliveries = 5;
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.NoNodeAvailable);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(6);
		AssertThat(flow.Carried).IsEqual(0);
		AssertThat(economy.IsDepleted(Mine1)).IsTrue();
	}

	[TestCase]
	public void MovesOnToTheNextNodeWhenOneDepletes()
	{
		var (economy, host, policy) = Make(mine1: 3);
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(10);
		AssertThat(economy.Remaining(Mine1)).IsEqual(0);
		AssertThat(economy.Remaining(Mine2)).IsEqual(93);
	}

	[TestCase]
	public void TwoCollectorsNeverTakeMoreThanTheNodeHolds()
	{
		var (economy, host, policy) = Make(mine1: 12, mine2: 0);
		policy.MaxDeliveries = 5;
		var a = new HarvestWorkflow(WorkerA, economy, host, policy);
		var b = new HarvestWorkflow(WorkerB, economy, host, policy);
		for (var i = 0; i < 200 && (a.Step() | b.Step()); i++) { }
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(12);
		AssertThat(a.Carried + b.Carried).IsEqual(0);
		AssertThat(economy.Remaining(Mine1)).IsEqual(0);
	}

	[TestCase]
	public void UnreachableNodeIsSkippedThenReportedWhenNoneRemain()
	{
		var (economy, host, policy) = Make();
		host.Unreachable.Add(Mine1);
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(10);
		AssertThat(economy.Remaining(Mine1)).IsEqual(100);

		host.Unreachable.Add(Mine2);
		var stuck = new HarvestWorkflow(WorkerB, economy, host, policy);
		Run(stuck);
		AssertThat(stuck.Result).IsEqual(HarvestResult.NodeUnreachable);
	}

	[TestCase]
	public void DestroyedNodeIsNotGathered()
	{
		var (economy, host, policy) = Make();
		host.Dead.Add(Mine1);
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(economy.Remaining(Mine1)).IsEqual(100);
		AssertThat(economy.Remaining(Mine2)).IsEqual(90);
	}

	[TestCase]
	public void InvalidDropOffIsConfigurableAndKeepsTheLoad()
	{
		var (economy, host, policy) = Make();
		policy.Stocks.Clear();
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.NoDropOffAvailable);
		AssertThat(flow.Carried).IsEqual(10);
		AssertThat(economy.Remaining(Mine1)).IsEqual(90);
	}

	[TestCase]
	public void FullStockSendsTheRemainderToAnotherDropOff()
	{
		var (economy, host, policy) = Make();
		policy.Stocks[Base1] = new ResourceStock(4);
		policy.Stocks[Base2] = new ResourceStock();
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(4);
		AssertThat(policy.Stocks[Base2].Amount("gold")).IsEqual(6);
		AssertThat(economy.Remaining(Mine1)).IsEqual(90);
	}

	[TestCase]
	public void CancelKeepsTheLoadAndResumeDeliversItOnce()
	{
		var (economy, host, policy) = Make();
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		for (var i = 0; i < 6 && flow.Carried < 4; i++) { flow.Step(); }
		AssertThat(flow.Carried).IsEqual(4);
		flow.Cancel();
		AssertThat(flow.Result).IsEqual(HarvestResult.Cancelled);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(0);
		AssertThat(flow.Step()).IsFalse();

		flow.Resume();
		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(4);
		AssertThat(economy.Remaining(Mine1)).IsEqual(96);
		AssertThat(flow.Carried).IsEqual(0);
	}

	[TestCase]
	public void ReassignKeepsTheLoadWithoutDuplicatingIt()
	{
		var (economy, host, policy) = Make();
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		for (var i = 0; i < 6 && flow.Carried < 4; i++) { flow.Step(); }
		AssertThat(flow.Assign(Mine2)).IsTrue();
		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(10);
		var taken = (100 - economy.Remaining(Mine1)) + (100 - economy.Remaining(Mine2));
		AssertThat(taken).IsEqual(10);
	}

	[TestCase]
	public void GatheredEventReportsTheNodeCollectedFromWhenAHandlerReassigns()
	{
		var (economy, host, policy) = Make();
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		var reassigned = false;
		economy.Collected += _ =>
		{
			if (!reassigned) { reassigned = true; flow.Assign(Mine2); }
		};
		for (var i = 0; i < 6 && !flow.Events.Any(e => e.Kind == HarvestEventKind.Gathered); i++) { flow.Step(); }
		var gathered = flow.Events.First(e => e.Kind == HarvestEventKind.Gathered);
		AssertThat(reassigned).IsTrue();
		AssertThat(gathered.Node).IsEqual(Mine1);
	}

	[TestCase]
	public void AssignRejectsDepletedNodes()
	{
		var (economy, host, policy) = Make(mine2: 0);
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		AssertThat(flow.Assign(Mine2)).IsFalse();
	}

	[TestCase]
	public void DeadCollectorCancelsAndKeepsTheLoad()
	{
		var (economy, host, policy) = Make();
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		for (var i = 0; i < 6 && flow.Carried < 4; i++) { flow.Step(); }
		host.Dead.Add(WorkerA);
		flow.Step();
		AssertThat(flow.Result).IsEqual(HarvestResult.Cancelled);
		AssertThat(flow.TakeCarried(out var type)).IsEqual(4);
		AssertThat(type).IsEqual("gold");
		AssertThat(flow.Carried).IsEqual(0);
	}

	[TestCase]
	public void WorkflowEventsAreDeterministic()
	{
		string Trace()
		{
			var (economy, host, policy) = Make();
			policy.MaxDeliveries = 2;
			var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
			Run(flow);
			return string.Join("|", flow.Events.Select(e => $"{e.Kind}:{e.Amount}:{e.Result}"));
		}
		AssertThat(Trace()).IsEqual(Trace());
	}

	[TestCase]
	public void CancelOnAFinishedWorkflowKeepsTheFirstResult()
	{
		var (economy, host, policy) = Make();
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		var finished = flow.Events.Count(e => e.Kind == HarvestEventKind.Finished);
		flow.Cancel();
		AssertThat(flow.Result).IsEqual(HarvestResult.Completed);
		AssertThat(flow.Events.Count(e => e.Kind == HarvestEventKind.Finished)).IsEqual(finished);
	}

	[TestCase]
	public void LoadKeepsItsTypeWhenADepletionHandlerRemovesTheNode()
	{
		var (economy, host, policy) = Make(mine1: 4, mine2: 0);
		economy.Depleted += e => economy.RemoveNode(e.Node);
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(4);
		AssertThat(flow.Carried).IsEqual(0);
	}

	[TestCase]
	public void CancelInsideACollectionHandlerStopsTheWorkflow()
	{
		var (economy, host, policy) = Make(mine1: 10, mine2: 0);
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		economy.Depleted += _ => flow.Cancel();
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.Cancelled);
		AssertThat(flow.IsDone).IsTrue();
		AssertThat(flow.Carried).IsEqual(10);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(0);
	}

	[TestCase]
	public void InvalidFirstDropOffDoesNotHideAValidOne()
	{
		var (economy, host, policy) = Make();
		policy.Stocks.Clear();
		policy.Stocks[Base2] = new ResourceStock();
		var flow = new HarvestWorkflow(WorkerA, economy, host, new FirstListedDropOff(policy, Base1, Base2));
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.Completed);
		AssertThat(policy.Stocks[Base2].Amount("gold")).IsEqual(10);
	}

	// Offers the drop-offs in Order (which a test may change), ignoring none but the excluded ones; counts the asks.
	private sealed class FirstListedDropOff : IHarvestPolicy
	{
		private readonly Policy _inner;
		public EntityId[] Order;
		public int Asked;
		public FirstListedDropOff(Policy inner, params EntityId[] order) { _inner = inner; Order = order; }
		public EntityId SelectNode(EntityId c, string t, ISet<EntityId> x) => _inner.SelectNode(c, t, x);
		public string ResourceType(EntityId c, EntityId n) => _inner.ResourceType(c, n);
		public int Capacity(EntityId c) => _inner.Capacity(c);
		public int CollectAmount(EntityId c, EntityId n) => _inner.CollectAmount(c, n);
		public float InteractionRange(EntityId c, EntityId t) => 1f;
		public EntityId SelectDropOff(EntityId c, string t, ISet<EntityId> x)
		{
			Asked++;
			return Order.FirstOrDefault(d => !x.Contains(d));
		}
		public ResourceStock? StockOf(EntityId d, string t) => _inner.StockOf(d, t);
		public bool ShouldContinue(EntityId c, int n) => _inner.ShouldContinue(c, n);
	}

	private static void RunUntilDelivered(HarvestWorkflow flow, int deliveries)
	{
		for (var i = 0; i < 200 && flow.Deliveries < deliveries && flow.Step(); i++) { }
		AssertThat(flow.Deliveries).IsEqual(deliveries);
	}

	[TestCase]
	public void NextLoadFromTheSameNodeGoesToTheDropOffThePolicyNowPicks()
	{
		var (economy, host, policy) = Make();
		policy.Stocks[Base2] = new ResourceStock();
		policy.MaxDeliveries = 3;
		var picker = new FirstListedDropOff(policy, Base1, Base2);
		var flow = new HarvestWorkflow(WorkerA, economy, host, picker);
		RunUntilDelivered(flow, 1);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(10);
		// A nearer drop-off is completed: the policy now prefers it.
		picker.Order = new[] { Base2, Base1 };
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.Completed);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(10);
		AssertThat(policy.Stocks[Base2].Amount("gold")).IsEqual(20);
		AssertThat(economy.Remaining(Mine1)).IsEqual(70);
		AssertThat(flow.Events.Where(e => e.Kind == HarvestEventKind.Delivered).Select(e => e.DropOff).ToArray())
			.ContainsExactly(Base1, Base2, Base2);
		// Once per load, not once per step of the walk.
		AssertThat(picker.Asked).IsEqual(3);
	}

	[TestCase]
	public void NextLoadFromASelectedNodeGoesToTheDropOffThePolicyNowPicks()
	{
		var (economy, host, policy) = Make(mine1: 10);
		policy.Stocks[Base2] = new ResourceStock();
		policy.MaxDeliveries = 2;
		var picker = new FirstListedDropOff(policy, Base1, Base2);
		var flow = new HarvestWorkflow(WorkerA, economy, host, picker);
		RunUntilDelivered(flow, 1);
		AssertThat(economy.IsDepleted(Mine1)).IsTrue();
		picker.Order = new[] { Base2, Base1 };
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.Completed);
		AssertThat(flow.Node).IsEqual(Mine2);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(10);
		AssertThat(policy.Stocks[Base2].Amount("gold")).IsEqual(10);
		AssertThat(picker.Asked).IsEqual(2);
	}

	[TestCase]
	public void AssignedNodeLoadGoesToTheDropOffThePolicyNowPicks()
	{
		var (economy, host, policy) = Make();
		policy.Stocks[Base2] = new ResourceStock();
		policy.MaxDeliveries = 2;
		var picker = new FirstListedDropOff(policy, Base1, Base2);
		var flow = new HarvestWorkflow(WorkerA, economy, host, picker);
		RunUntilDelivered(flow, 1);
		picker.Order = new[] { Base2, Base1 };
		AssertThat(flow.Assign(Mine2)).IsTrue();
		Run(flow);
		AssertThat(policy.Stocks[Base2].Amount("gold")).IsEqual(10);
		AssertThat(economy.Remaining(Mine2)).IsEqual(90);
	}

	[TestCase]
	public void ResumeOnTheWayToADropOffAsksAgain()
	{
		var (economy, host, policy) = Make();
		policy.Stocks[Base2] = new ResourceStock();
		var picker = new FirstListedDropOff(policy, Base1, Base2);
		var flow = new HarvestWorkflow(WorkerA, economy, host, picker);
		for (var i = 0; i < 50 && flow.DropOff != Base1; i++) { flow.Step(); }
		AssertThat(flow.Phase).IsEqual(HarvestPhase.MovingToDropOff);
		host.At.Remove(WorkerA); // still walking
		picker.Order = new[] { Base2, Base1 };
		flow.Resume();
		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(0);
		AssertThat(policy.Stocks[Base2].Amount("gold")).IsEqual(10);
	}

	[TestCase]
	public void UnreachableDropOffIsSkippedForEachLoad()
	{
		var (economy, host, policy) = Make();
		policy.Stocks[Base2] = new ResourceStock();
		policy.MaxDeliveries = 2;
		host.Unreachable.Add(Base1);
		var picker = new FirstListedDropOff(policy, Base1, Base2);
		var flow = new HarvestWorkflow(WorkerA, economy, host, picker);
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.Completed);
		AssertThat(policy.Stocks[Base2].Amount("gold")).IsEqual(20);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(0);
	}

	[TestCase]
	public void FullDropOffIsSkippedForEachLoad()
	{
		var (economy, host, policy) = Make();
		policy.Stocks[Base1] = new ResourceStock(0);
		policy.Stocks[Base2] = new ResourceStock();
		policy.MaxDeliveries = 2;
		var flow = new HarvestWorkflow(WorkerA, economy, host, new FirstListedDropOff(policy, Base1, Base2));
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.Completed);
		AssertThat(policy.Stocks[Base2].Amount("gold")).IsEqual(20);
	}

	[TestCase]
	public void ReassignmentToAnotherTypeIsResumedAfterTheDelivery()
	{
		var (economy, host, policy) = Make();
		var iron = new EntityId(3, 1);
		economy.AddNode(iron, "iron", 50);
		policy.MaxDeliveries = 2;
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		for (var i = 0; i < 6 && flow.Carried < 4; i++) { flow.Step(); }
		AssertThat(flow.Assign(iron)).IsTrue();
		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("iron")).IsEqual(10);
		AssertThat(economy.Remaining(iron)).IsEqual(40);
	}

	[TestCase]
	public void AssignClearsDropOffExclusions()
	{
		var (economy, host, policy) = Make();
		var full = new ResourceStock(4);
		policy.Stocks[Base1] = full;
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		// Deliver 4 into the small stock; the remaining 6 find it full, so it is excluded.
		for (var i = 0; i < 50 && !(full.Amount("gold") == 4 && flow.Phase == HarvestPhase.MovingToDropOff); i++) { flow.Step(); }
		AssertThat(flow.Carried).IsEqual(6);
		policy.Stocks[Base1] = new ResourceStock();
		AssertThat(flow.Assign(Mine2)).IsTrue();
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.Completed);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(10);
	}

	[TestCase]
	public void LeavingRangeSendsTheCollectorBackBeforeTransfer()
	{
		var (economy, host, policy) = Make();
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		while (flow.Phase != HarvestPhase.Gathering) { flow.Step(); }
		host.At.Remove(WorkerA);
		flow.Step();
		AssertThat(economy.Remaining(Mine1)).IsEqual(100);
		AssertThat(flow.Phase).IsEqual(HarvestPhase.MovingToNode);

		Run(flow);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(10);
	}

	[TestCase]
	public void TakingTheLoadBeforeDeliveryIsNotADelivery()
	{
		var (economy, host, policy) = Make();
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		while (flow.Phase != HarvestPhase.Delivering) { flow.Step(); }
		flow.TakeCarried(out _);
		flow.Step();
		AssertThat(flow.Deliveries).IsEqual(0);
		AssertThat(policy.Stocks[Base1].Amount("gold")).IsEqual(0);
	}

	/// <summary>A policy whose collection-amount callback lets game code take from the source mid-decision.</summary>
	private sealed class MutatingPolicy : IHarvestPolicy
	{
		public Policy Inner = null!;
		public System.Action? OnCollectAmount;
		public EntityId SelectNode(EntityId collector, string carriedType, ISet<EntityId> excluded) => Inner.SelectNode(collector, carriedType, excluded);
		public int Capacity(EntityId collector) => Inner.Capacity(collector);
		public string ResourceType(EntityId collector, EntityId node) => Inner.ResourceType(collector, node);
		public int CollectAmount(EntityId collector, EntityId node)
		{
			var hook = OnCollectAmount;
			OnCollectAmount = null;
			hook?.Invoke();
			return Inner.CollectAmount(collector, node);
		}
		public float InteractionRange(EntityId collector, EntityId target) => Inner.InteractionRange(collector, target);
		public EntityId SelectDropOff(EntityId collector, string type, ISet<EntityId> excluded) => Inner.SelectDropOff(collector, type, excluded);
		public ResourceStock? StockOf(EntityId dropOff, string type) => Inner.StockOf(dropOff, type);
		public bool ShouldContinue(EntityId collector, int deliveries) => Inner.ShouldContinue(collector, deliveries);
	}

	[TestCase]
	public void StaleSourceRevisionMovesNothingAndIsRetried()
	{
		var (economy, host, inner) = Make(mine1: 5);
		var policy = new MutatingPolicy { Inner = inner };
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		while (flow.Phase != HarvestPhase.Gathering) { flow.Step(); }
		// Game code takes from the source after the collector read it and before its extraction.
		policy.OnCollectAmount = () => economy.Extract(Mine1, "gold", 3, WorkerB);
		var revision = economy.Revision(Mine1);
		flow.Step();
		AssertThat(economy.Revision(Mine1)).IsEqual(revision + 1);
		AssertThat(economy.Remaining(Mine1)).IsEqual(2);
		AssertThat(flow.Carried).IsEqual(0);
		AssertThat(flow.Events.Any(e => e.Kind == HarvestEventKind.Gathered)).IsFalse();
		AssertThat(flow.Phase).IsEqual(HarvestPhase.Gathering);

		// The next tick decides again against the current source and takes what is left.
		flow.Step();
		AssertThat(flow.Carried).IsEqual(2);
		AssertThat(economy.Remaining(Mine1)).IsEqual(0);
	}

	[TestCase]
	public void DrainsASalvageSourceThroughTheSameExtraction()
	{
		var (economy, host, policy) = Make();
		var wreck = new EntityId(8, 1);
		AssertThat(economy.AddSalvage(wreck, new[] { new ResourceQuantity("metal", 7), new ResourceQuantity("fuel", 3) })).IsTrue();
		policy.Nodes.Clear();
		policy.Nodes.Add(wreck);
		policy.MaxDeliveries = 10;
		var depleted = new List<ResourceDepleted>();
		economy.Depleted += depleted.Add;
		var flow = new HarvestWorkflow(WorkerA, economy, host, policy);
		Run(flow);
		AssertThat(flow.Result).IsEqual(HarvestResult.NoNodeAvailable);
		AssertThat(policy.Stocks[Base1].Amount("metal")).IsEqual(7);
		AssertThat(policy.Stocks[Base1].Amount("fuel")).IsEqual(3);
		AssertThat(economy.IsDepleted(wreck)).IsTrue();
		AssertThat(depleted.Select(d => d.Type).ToArray()).ContainsExactly(new[] { "metal", "fuel" });
		AssertThat(flow.Carried).IsEqual(0);
	}
}
