namespace Cohors.Gameplay;

using System.Collections.Generic;
using Cohors.Core;
using Cohors.Economy;

/// <summary>Where a harvest workflow is. Advances only inside <see cref="HarvestWorkflow.Step"/>.</summary>
public enum HarvestPhase { Selecting, MovingToNode, Gathering, MovingToDropOff, Delivering, Done }

/// <summary>How a workflow ended (<see cref="HarvestWorkflow.Result"/>); <see cref="None"/> while it runs.</summary>
public enum HarvestResult
{
	None,
	/// <summary>The game's <see cref="IHarvestPolicy.ShouldContinue"/> said stop after a delivery.</summary>
	Completed,
	/// <summary>Cancelled by the caller; whatever was carried is still in <see cref="HarvestWorkflow.Carried"/>.</summary>
	Cancelled,
	/// <summary>No node is left (all depleted, destroyed or excluded) and nothing more can be gathered.</summary>
	NoNodeAvailable,
	/// <summary>Every candidate node was unreachable.</summary>
	NodeUnreachable,
	/// <summary>No valid drop-off exists, or every one was unreachable or full. The load is kept.</summary>
	NoDropOffAvailable,
}

public enum HarvestEventKind { NodeAssigned, Gathered, Delivered, Finished }

/// <summary>
/// A workflow event. Gathering and depletion are not repeated here: they are the economy's own E-05
/// events (<see cref="ResourceCollected"/>, <see cref="ResourceDepleted"/>), raised by <see cref="ResourceEconomy"/>.
/// </summary>
public readonly record struct HarvestEvent(HarvestEventKind Kind, EntityId Collector, EntityId Node, EntityId DropOff, string Type, int Amount, HarvestResult Result);

/// <summary>Movement and entity capability the workflow requests; it never moves or queries entities itself.</summary>
public interface IHarvestHost
{
	/// <summary>False for a destroyed or despawned entity.</summary>
	bool IsAlive(EntityId entity);

	/// <summary>Asks movement to take <paramref name="collector"/> to <paramref name="target"/>. False means unreachable.</summary>
	bool MoveTo(EntityId collector, EntityId target);

	/// <summary>Whether the collector is close enough to interact with <paramref name="target"/>.</summary>
	bool InRange(EntityId collector, EntityId target, float range);
}

/// <summary>Every game decision of the workflow. Nothing here assumes workers, gold or a town hall.</summary>
public interface IHarvestPolicy
{
	/// <summary>Picks a node, or <see cref="EntityId.Invalid"/>. <paramref name="excluded"/> holds nodes already found unreachable.</summary>
	EntityId SelectNode(EntityId collector, string carriedType, ISet<EntityId> excluded);

	/// <summary>The most the collector carries.</summary>
	/// <remarks>Read once when the workflow is constructed; later changes are not applied to a running workflow.</remarks>
	int Capacity(EntityId collector);

	/// <summary>
	/// The resource type the collector takes from <paramref name="node"/> (a source may hold several), or ""
	/// when it should take nothing from it. The workflow gathers one type per trip.
	/// </summary>
	string ResourceType(EntityId collector, EntityId node);

	/// <summary>How much to take in one step; the workflow bounds it by free capacity and by the node.</summary>
	int CollectAmount(EntityId collector, EntityId node);

	float InteractionRange(EntityId collector, EntityId target);

	/// <summary>Picks a drop-off for <paramref name="type"/>, or <see cref="EntityId.Invalid"/>; skips <paramref name="excluded"/>.</summary>
	/// <remarks>
	/// Asked once per load, when the collector starts to carry it to a drop-off, and again only when the chosen one
	/// turns out unreachable, full or invalid. A drop-off that becomes available while the collector walks is used
	/// from the next load on, or at once after <see cref="HarvestWorkflow.Resume"/>.
	/// </remarks>
	EntityId SelectDropOff(EntityId collector, string type, ISet<EntityId> excluded);

	/// <summary>The stock behind a drop-off, or null when it is not (or no longer) a valid target.</summary>
	ResourceStock? StockOf(EntityId dropOff, string type);

	/// <summary>Called after each delivery; false ends the workflow as <see cref="HarvestResult.Completed"/>.</summary>
	bool ShouldContinue(EntityId collector, int deliveries);
}

/// <summary>
/// The gather-and-deliver loop of one collector (M8-03): choose a node, move into range, collect a bounded
/// amount into the collector's load, move to a drop-off, deposit, then repeat or finish as the policy says.
/// It orchestrates only: amounts stay in <see cref="ResourceEconomy"/> and <see cref="ResourceStock"/>,
/// movement behind <see cref="IHarvestHost"/>. It has no scheduler dependency: a task wrapper calls
/// <see cref="Step"/> once per simulation tick, and maps <see cref="Result"/> to its terminal state.
/// <para>
/// Gathering goes through <see cref="ResourceEconomy.ExtractInto"/> with the collector and the source revision
/// read when the gather decision starts, so a source changed by game code during that decision is never
/// extracted from on stale data. Collectors stepped one after another each see the previous one's result.
/// </para>
/// <para>
/// Accounting: <see cref="Carried"/> is the only place a collected amount lives between node and stock.
/// A deposit subtracts exactly what the stock accepted, so a collector never deposits more than it carries
/// and a refused remainder is kept. <see cref="Cancel"/> and failures keep the load; the caller delivers it
/// through a new workflow (<see cref="Resume"/>) or <see cref="TakeCarried"/>s it.
/// </para>
/// </summary>
public sealed class HarvestWorkflow
{
	private readonly ResourceEconomy _economy;
	private readonly IHarvestHost _host;
	private readonly IHarvestPolicy _policy;
	private readonly HashSet<EntityId> _badNodes = new();
	private readonly HashSet<EntityId> _badDropOffs = new();
	private readonly List<HarvestEvent> _events = new();
	private readonly ResourceStock _cargo;
	private bool _moving;
	// A node assigned while a load of another type had to be delivered first; resumed after that delivery.
	private EntityId _assigned = EntityId.Invalid;
	// Set when no node is left but a load must still be delivered; the workflow then ends with this result.
	private HarvestResult _pendingEnd = HarvestResult.None;

	public HarvestWorkflow(EntityId collector, ResourceEconomy economy, IHarvestHost host, IHarvestPolicy policy)
	{
		Collector = collector;
		_economy = economy;
		_host = host;
		_policy = policy;
		_cargo = new ResourceStock(System.Math.Max(policy.Capacity(collector), 0));
	}

	public EntityId Collector { get; }
	public HarvestPhase Phase { get; private set; } = HarvestPhase.Selecting;
	public HarvestResult Result { get; private set; } = HarvestResult.None;
	public bool IsDone => Phase == HarvestPhase.Done;
	public EntityId Node { get; private set; } = EntityId.Invalid;
	public EntityId DropOff { get; private set; } = EntityId.Invalid;

	/// <summary>What the collector holds, taken from a node and not yet in a stock. It lives in a finite-capacity cargo <see cref="ResourceStock"/>.</summary>
	public int Carried => CarriedType.Length == 0 ? 0 : _cargo.Amount(CarriedType);

	/// <summary>The resource type of the load, or "" when empty.</summary>
	public string CarriedType { get; private set; } = "";
	public int Deliveries { get; private set; }

	/// <summary>Events since the last <see cref="DrainEvents"/>.</summary>
	public IReadOnlyList<HarvestEvent> Events => _events;

	public IReadOnlyList<HarvestEvent> DrainEvents()
	{
		var copy = _events.ToArray();
		_events.Clear();
		return copy;
	}

	/// <summary>
	/// Points the collector at <paramref name="node"/> (reassignment). The load is kept; a load of another
	/// type is delivered first. Ignored once the workflow is done.
	/// </summary>
	public bool Assign(EntityId node)
	{
		if (IsDone || !IsGatherable(node))
		{
			return false;
		}
		_badNodes.Clear();
		_badDropOffs.Clear();
		_pendingEnd = HarvestResult.None;
		SetNode(node);
		_moving = false;
		var deliverFirst = Carried > 0 && CarriedType != TypeOf(node);
		_assigned = deliverFirst ? node : EntityId.Invalid;
		if (deliverFirst)
		{
			StartDropOffLeg();
		}
		else
		{
			Phase = HarvestPhase.MovingToNode;
		}
		return true;
	}

	/// <summary>Stops the workflow. The load stays in <see cref="Carried"/>: nothing is deposited or dropped.</summary>
	public void Cancel()
	{
		if (!IsDone)
		{
			Finish(HarvestResult.Cancelled);
		}
	}

	/// <summary>Hands the load to the caller (for example to drop it elsewhere) and empties it.</summary>
	public int TakeCarried(out string type)
	{
		type = CarriedType;
		var amount = type.Length == 0 ? 0 : _cargo.Withdraw(type, _cargo.Amount(type));
		CarriedType = "";
		return amount;
	}

	/// <summary>
	/// Restarts a done workflow, keeping its load, so a failed or cancelled run can be retried. On a running workflow
	/// (after an interruption) it keeps the phase and only asks movement again on the next step; a collector on its
	/// way to a drop-off also asks <see cref="IHarvestPolicy.SelectDropOff"/> again, so a drop-off completed meanwhile
	/// can be taken for the load it carries.
	/// </summary>
	public void Resume()
	{
		if (!IsDone)
		{
			_moving = false;
			if (Phase == HarvestPhase.MovingToDropOff)
			{
				DropOff = EntityId.Invalid;
			}
			return;
		}
		Result = HarvestResult.None;
		_badNodes.Clear();
		_badDropOffs.Clear();
		_pendingEnd = HarvestResult.None;
		_assigned = EntityId.Invalid;
		_moving = false;
		if (Carried > 0)
		{
			StartDropOffLeg();
		}
		else
		{
			Phase = HarvestPhase.Selecting;
		}
	}

	/// <summary>Advances one simulation tick. Returns true while the workflow is still running.</summary>
	public bool Step()
	{
		if (IsDone)
		{
			return false;
		}
		if (!_host.IsAlive(Collector))
		{
			Finish(HarvestResult.Cancelled);
			return false;
		}
		switch (Phase)
		{
			case HarvestPhase.Selecting: Select(); break;
			case HarvestPhase.MovingToNode: MoveToNode(); break;
			case HarvestPhase.Gathering: Gather(); break;
			case HarvestPhase.MovingToDropOff: MoveToDropOff(); break;
			case HarvestPhase.Delivering: Deliver(); break;
		}
		return !IsDone;
	}

	private string TypeOf(EntityId node) => _policy.ResourceType(Collector, node) ?? "";

	private bool IsGatherable(EntityId node) =>
		node.IsValid && _economy.HasNode(node) && _economy.Remaining(node, TypeOf(node)) > 0 && _host.IsAlive(node);

	private void SetNode(EntityId node)
	{
		Node = node;
		_events.Add(new HarvestEvent(HarvestEventKind.NodeAssigned, Collector, node, EntityId.Invalid, TypeOf(node), 0, HarvestResult.None));
	}

	private void Select()
	{
		// A node the policy offers but that is depleted or destroyed is skipped, not an unreachable one.
		var skipped = new HashSet<EntityId>(_badNodes);
		var node = _assigned;
		_assigned = EntityId.Invalid;
		if (!node.IsValid || !IsGatherable(node))
		{
			node = _policy.SelectNode(Collector, CarriedType, skipped);
		}
		while (node.IsValid && !skipped.Contains(node) && !IsGatherable(node))
		{
			skipped.Add(node);
			node = _policy.SelectNode(Collector, CarriedType, skipped);
		}
		if (node.IsValid && !skipped.Contains(node))
		{
			SetNode(node);
			_moving = false;
			if (Carried > 0 && CarriedType != TypeOf(node))
			{
				StartDropOffLeg();
			}
			else
			{
				Phase = HarvestPhase.MovingToNode;
			}
			return;
		}
		// Nothing to gather: deliver what is held first, then end with the reason.
		var reason = _badNodes.Count > 0 ? HarvestResult.NodeUnreachable : HarvestResult.NoNodeAvailable;
		if (Carried > 0)
		{
			_pendingEnd = reason;
			StartDropOffLeg();
			return;
		}
		Finish(reason);
	}

	private void MoveToNode()
	{
		if (!IsGatherable(Node))
		{
			Phase = HarvestPhase.Selecting;
			return;
		}
		if (_host.InRange(Collector, Node, _policy.InteractionRange(Collector, Node)))
		{
			Phase = HarvestPhase.Gathering;
			return;
		}
		if (!_moving)
		{
			_moving = true;
			if (!_host.MoveTo(Collector, Node))
			{
				_badNodes.Add(Node);
				_moving = false;
				Phase = HarvestPhase.Selecting;
			}
		}
	}

	private void Gather()
	{
		// The revision the decision below is made against. Policy callbacks run before the extraction; if one
		// changes the source, ExtractInto refuses the stale request (0) and the collector decides again next tick.
		var revision = _economy.Revision(Node);
		if (!IsGatherable(Node))
		{
			Phase = HarvestPhase.Selecting;
			return;
		}
		if (!_host.InRange(Collector, Node, _policy.InteractionRange(Collector, Node)))
		{
			_moving = false;
			Phase = HarvestPhase.MovingToNode;
			return;
		}
		// Read the type first: a depletion handler may remove the node before Collect returns.
		// Capture the node too: a collection handler may call Assign and change Node before the event is built.
		var node = Node;
		var type = TypeOf(node);
		if (type.Length == 0 || (Carried > 0 && CarriedType != type))
		{
			// The load is of another type (the node's first type ran out): deliver it before taking this one.
			if (type.Length == 0)
			{
				_moving = false;
				Phase = HarvestPhase.Selecting;
			}
			else
			{
				StartDropOffLeg();
			}
			return;
		}
		var room = _cargo.Room(type);
		var got = room > 0 ? _economy.ExtractInto(node, type, _cargo, System.Math.Min(_policy.CollectAmount(Collector, node), room), Collector, revision) : 0;
		if (got > 0)
		{
			CarriedType = type;
			_events.Add(new HarvestEvent(HarvestEventKind.Gathered, Collector, node, EntityId.Invalid, type, got, HarvestResult.None));
		}
		if (IsDone)
		{
			// A collection handler cancelled the workflow: the units stay in the cargo, nothing else happens.
			return;
		}
		if (_cargo.Room(CarriedType.Length == 0 ? type : CarriedType) <= 0)
		{
			StartDropOffLeg();
		}
		else if (!IsGatherable(Node))
		{
			Phase = HarvestPhase.Selecting;
		}
	}

	/// <summary>
	/// The collector starts to carry a load to a drop-off: forget the previous one so the policy is asked for this
	/// load (once; <see cref="MoveToDropOff"/> keeps the choice while walking and delivering).
	/// </summary>
	private void StartDropOffLeg()
	{
		DropOff = EntityId.Invalid;
		_moving = false;
		Phase = HarvestPhase.MovingToDropOff;
	}

	private void MoveToDropOff()
	{
		if (Carried <= 0)
		{
			Phase = HarvestPhase.Selecting;
			return;
		}
		if (!DropOff.IsValid || _badDropOffs.Contains(DropOff) || _policy.StockOf(DropOff, CarriedType) == null)
		{
			// A candidate with no valid stock is skipped, and the policy is asked again.
			var skipped = new HashSet<EntityId>(_badDropOffs);
			DropOff = _policy.SelectDropOff(Collector, CarriedType, skipped);
			while (DropOff.IsValid && !skipped.Contains(DropOff) && _policy.StockOf(DropOff, CarriedType) == null)
			{
				skipped.Add(DropOff);
				DropOff = _policy.SelectDropOff(Collector, CarriedType, skipped);
			}
			_moving = false;
			if (!DropOff.IsValid || skipped.Contains(DropOff))
			{
				DropOff = EntityId.Invalid;
				Finish(HarvestResult.NoDropOffAvailable);
				return;
			}
		}
		if (_host.InRange(Collector, DropOff, _policy.InteractionRange(Collector, DropOff)))
		{
			Phase = HarvestPhase.Delivering;
			return;
		}
		if (!_moving)
		{
			_moving = true;
			if (!_host.MoveTo(Collector, DropOff))
			{
				_badDropOffs.Add(DropOff);
				_moving = false;
			}
		}
	}

	private void Deliver()
	{
		if (Carried <= 0)
		{
			// The load was taken away (TakeCarried): not a delivery.
			_moving = false;
			Phase = HarvestPhase.MovingToDropOff;
			return;
		}
		var stock = _policy.StockOf(DropOff, CarriedType);
		if (stock == null)
		{
			_badDropOffs.Add(DropOff);
			_moving = false;
			Phase = HarvestPhase.MovingToDropOff;
			return;
		}
		if (!_host.InRange(Collector, DropOff, _policy.InteractionRange(Collector, DropOff)))
		{
			_moving = false;
			Phase = HarvestPhase.MovingToDropOff;
			return;
		}
		// Withdraw exactly what the stock accepts, so nothing is lost or duplicated.
		var accepted = System.Math.Min(Carried, stock.Room(CarriedType));
		if (accepted > 0)
		{
			stock.Deposit(CarriedType, _cargo.Withdraw(CarriedType, accepted));
			_events.Add(new HarvestEvent(HarvestEventKind.Delivered, Collector, Node, DropOff, CarriedType, accepted, HarvestResult.None));
		}
		if (Carried > 0)
		{
			// The stock was full: keep the remainder and look for another drop-off.
			_badDropOffs.Add(DropOff);
			_moving = false;
			Phase = HarvestPhase.MovingToDropOff;
			return;
		}
		CarriedType = "";
		_badDropOffs.Clear();
		Deliveries++;
		if (_pendingEnd != HarvestResult.None)
		{
			Finish(_pendingEnd);
			return;
		}
		if (!_policy.ShouldContinue(Collector, Deliveries))
		{
			Finish(HarvestResult.Completed);
			return;
		}
		_moving = false;
		Phase = HarvestPhase.Selecting;
	}

	private void Finish(HarvestResult result)
	{
		Result = result;
		Phase = HarvestPhase.Done;
		_events.Add(new HarvestEvent(HarvestEventKind.Finished, Collector, Node, DropOff, CarriedType, Carried, result));
	}
}
