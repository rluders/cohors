namespace Cohors.Gameplay;

using System;
using System.Collections.Generic;
using Godot;
using Cohors.Core;

/// <summary>What the host wants a contained entity to be while inside. The core only reports it; it never removes the entity from the simulation.</summary>
public enum OccupantMode
{
	/// <summary>The occupant keeps being simulated (a garrisoned unit that can still shoot, for example).</summary>
	Active,

	/// <summary>The host's systems should skip the occupant (cargo). It stays in the world and keeps its identity and ownership.</summary>
	Suspended,
}

/// <summary>What happens to the occupants when their container is destroyed.</summary>
public enum ContainerDestroyedOutcome
{
	/// <summary>Occupants leave the relationship alive; the host places them (game-specific).</summary>
	Eject,

	/// <summary>Occupants are lost with the container; the host destroys them (the registry cascades the notification).</summary>
	Destroy,
}

/// <summary>Host-authored capacity and acceptance policy of one container (M9-02).</summary>
public interface IContainmentRules
{
	/// <summary>Capacity in host-defined slots (not occupants). Each occupant costs <see cref="SlotsFor"/> slots.</summary>
	int Capacity { get; }
	OccupantMode OccupantMode { get; }
	ContainerDestroyedOutcome OnContainerDestroyed { get; }

	/// <summary>Eligibility (ownership, faction, size...). Called after the registry's own checks and before any mutation.</summary>
	bool Accepts(EntityId container, EntityId occupant);

	/// <summary>Slots the occupant takes in the container (size policy). Must be at least 1, otherwise the enter is rejected. Evaluated once, when the occupant enters.</summary>
	int SlotsFor(EntityId container, EntityId occupant) => 1;

	/// <summary>Host validation of the exit position (blocked tile, out of range...). Exit restores spatial participation there only when this returns true.</summary>
	bool ValidateExit(EntityId container, EntityId occupant, Vector3 position) => true;

	/// <summary>Where a forced ejection or container destruction should place the occupant, or null when the host places it. A position that fails <see cref="ValidateExit"/> is reported as null.</summary>
	Vector3? EjectPosition(EntityId container, EntityId occupant) => null;
}

/// <summary>Default <see cref="IContainmentRules"/>: fixed values plus an optional acceptance callback.</summary>
public sealed class ContainmentRules : IContainmentRules
{
	public int Capacity { get; init; }
	public OccupantMode OccupantMode { get; init; } = OccupantMode.Active;
	public ContainerDestroyedOutcome OnContainerDestroyed { get; init; } = ContainerDestroyedOutcome.Eject;
	public Func<EntityId, EntityId, bool>? Acceptance { get; init; }
	public Func<EntityId, EntityId, int>? Slots { get; init; }
	public Func<EntityId, EntityId, Vector3, bool>? ExitValidator { get; init; }
	public Func<EntityId, EntityId, Vector3?>? EjectPlacement { get; init; }

	public bool Accepts(EntityId container, EntityId occupant) => Acceptance == null || Acceptance(container, occupant);

	public int SlotsFor(EntityId container, EntityId occupant) => Slots == null ? 1 : Slots(container, occupant);

	public bool ValidateExit(EntityId container, EntityId occupant, Vector3 position) =>
		ExitValidator == null || ExitValidator(container, occupant, position);

	public Vector3? EjectPosition(EntityId container, EntityId occupant) => EjectPlacement?.Invoke(container, occupant);
}

public enum ContainmentResult
{
	Ok,
	UnknownContainer,
	StaleContainer,
	StaleOccupant,
	SelfContainment,
	AlreadyContained,
	WouldCreateCycle,
	CapacityExceeded,

	/// <summary>The host rejected the exit position (<see cref="IContainmentRules.ValidateExit"/>); the occupant stays inside.</summary>
	ExitBlocked,
	Rejected,
	NotContained,
	DuplicateInBatch,

	/// <summary>An all-or-nothing batch was not applied because another item failed.</summary>
	BatchAborted,
}

public enum ContainmentEventKind
{
	Entered,
	Exited,

	/// <summary>Forced removal (host request or container destroyed with <see cref="ContainerDestroyedOutcome.Eject"/>).</summary>
	Ejected,

	/// <summary>Moved atomically between containers: <see cref="ContainmentEvent.Container"/> is the source, <see cref="ContainmentEvent.Other"/> the destination.</summary>
	Transferred,

	OccupantDestroyed,

	/// <summary>The container was destroyed (<see cref="ContainmentEvent.Occupant"/> is invalid); its occupants follow as events.</summary>
	ContainerDestroyed,

	/// <summary>The occupant is lost with its destroyed container (<see cref="ContainerDestroyedOutcome.Destroy"/>); the host destroys it.</summary>
	OccupantLost,
}

/// <param name="Position">Validated exit position for <see cref="ContainmentEventKind.Exited"/> and, when the host supplied one, <see cref="ContainmentEventKind.Ejected"/>; null otherwise.</param>
public readonly record struct ContainmentEvent(ContainmentEventKind Kind, EntityId Container, EntityId Occupant, EntityId Other, Vector3? Position = null);

public readonly record struct ExitRequest(EntityId Occupant, Vector3 Position);

public enum StagedKind
{
	Enter,
	Exit,
}

/// <summary>The outcome of one staged request applied by <see cref="ContainmentRegistry.Commit"/>.</summary>
public readonly record struct StagedOutcome(long Tick, long Sequence, StagedKind Kind, EntityId Container, EntityId Occupant, ContainmentResult Result);

/// <summary>An immutable copy of one container's state; later changes do not affect it.</summary>
public sealed record ContainerSnapshot(
	EntityId Container,
	int Capacity,
	int UsedSlots,
	OccupantMode OccupantMode,
	IReadOnlyList<EntityId> Occupants);

/// <summary>
/// Containment (M9-02): an explicit container-to-occupant relationship over entity IDs, separate
/// from squads. It owns membership and nothing else: it never touches SimulationWorld, positions,
/// ownership or Nodes (parenting is an adapter concern). Every operation validates before it mutates,
/// so enter, exit and transfer are atomic. Capacity is counted in host-defined slots.
/// Hosts that want deterministic same-tick contention stage requests (<see cref="StageEnter"/>,
/// <see cref="StageExit"/>) and apply them at the tick boundary with <see cref="Commit"/>, which orders
/// them by command sequence, then <see cref="EntityId.Packed"/>, regardless of staging order. The direct
/// <see cref="Enter"/>/<see cref="Exit"/> calls apply immediately in call order. A contained entity is
/// non-spatial (<see cref="IsSpatial"/>) but stays addressable through the container queries. Occupants
/// keep join order. Events are buffered (bounded) for the host to drain; each transition emits exactly once.
/// </summary>
public sealed class ContainmentRegistry
{
	/// <summary>Default ceiling on buffered events when the host never calls <see cref="ClearEvents"/>.</summary>
	public const int DefaultMaxEvents = 4096;

	private sealed class Container
	{
		public IContainmentRules Rules = null!;
		public readonly List<EntityId> Occupants = new();
		public readonly Dictionary<EntityId, int> Cost = new();
		public int UsedSlots;
	}

	private readonly record struct Staged(long Sequence, StagedKind Kind, EntityId Container, EntityId Occupant, Vector3 Position, int Order);

	private readonly Dictionary<EntityId, Container> _containers = new();
	private readonly List<EntityId> _containerOrder = new();
	private readonly Dictionary<EntityId, EntityId> _containerOf = new();
	private readonly List<ContainmentEvent> _events = new();
	private readonly List<Staged> _staged = new();
	private readonly Func<EntityId, bool> _isAlive;
	private readonly int _maxEvents;

	/// <param name="isAlive">Liveness lookup (read-only entity lookup, stale IDs are not alive); null treats every valid ID as alive.</param>
	/// <param name="maxEvents">Ceiling on buffered events; further events are dropped and counted in <see cref="DroppedEvents"/>.</param>
	public ContainmentRegistry(Func<EntityId, bool>? isAlive = null, int maxEvents = DefaultMaxEvents)
	{
		_isAlive = isAlive ?? (id => id.IsValid);
		_maxEvents = Math.Max(0, maxEvents);
	}

	public IReadOnlyList<ContainmentEvent> Events => _events;

	/// <summary>Events discarded because the buffer was full. State changes still happened; only the notification was lost.</summary>
	public int DroppedEvents { get; private set; }

	/// <summary>Clears the buffered events once the host has delivered them.</summary>
	public void ClearEvents() => _events.Clear();

	/// <summary>Requests staged and not yet committed.</summary>
	public int PendingCount => _staged.Count;

	/// <summary>Registers a container. Returns false for an invalid, stale or already registered ID, null rules, or negative capacity.</summary>
	public bool RegisterContainer(EntityId container, IContainmentRules rules)
	{
		if (rules == null || !container.IsValid || !_isAlive(container) || _containers.ContainsKey(container) || rules.Capacity < 0)
		{
			return false;
		}
		_containers.Add(container, new Container { Rules = rules });
		_containerOrder.Add(container);
		return true;
	}

	public bool IsContainer(EntityId id) => _containers.ContainsKey(id);

	public bool IsContained(EntityId occupant) => _containerOf.ContainsKey(occupant);

	/// <summary>
	/// False while the entity is inside a container: it takes no part in movement, selection, vision, target
	/// acquisition or spatial queries until it exits. Spatial adapters filter with this.
	/// </summary>
	public bool IsSpatial(EntityId id) => !_containerOf.ContainsKey(id);

	/// <summary>The container holding <paramref name="occupant"/>, or <see cref="EntityId.Invalid"/>.</summary>
	public EntityId ContainerOf(EntityId occupant) => _containerOf.TryGetValue(occupant, out var c) ? c : EntityId.Invalid;

	/// <summary>True when the occupant is inside a container whose rules suspend it; hosts use this to skip it in simulation (in addition to being non-spatial).</summary>
	public bool IsSuspended(EntityId occupant) =>
		_containerOf.TryGetValue(occupant, out var c) && _containers[c].Rules.OccupantMode == OccupantMode.Suspended;

	/// <summary>Slots still free in the container, or -1 for an unknown container.</summary>
	public int FreeSlots(EntityId container) =>
		_containers.TryGetValue(container, out var state) ? state.Rules.Capacity - state.UsedSlots : -1;

	/// <summary>An immutable snapshot, or null for an unknown container.</summary>
	public ContainerSnapshot? Snapshot(EntityId container)
	{
		if (!_containers.TryGetValue(container, out var state))
		{
			return null;
		}
		return new ContainerSnapshot(container, state.Rules.Capacity, state.UsedSlots, state.Rules.OccupantMode, state.Occupants.ToArray());
	}

	/// <summary>Immutable snapshots of every container, in registration order.</summary>
	public IReadOnlyList<ContainerSnapshot> SnapshotAll()
	{
		var all = new List<ContainerSnapshot>(_containerOrder.Count);
		foreach (var id in _containerOrder)
		{
			all.Add(Snapshot(id)!);
		}
		return all.ToArray();
	}

	/// <summary>Stages an enter request for the next <see cref="Commit"/>. <paramref name="sequence"/> is the host's command sequence.</summary>
	public void StageEnter(long sequence, EntityId container, EntityId occupant) =>
		_staged.Add(new Staged(sequence, StagedKind.Enter, container, occupant, default, _staged.Count));

	/// <summary>Stages an exit request (with the host's chosen exit position) for the next <see cref="Commit"/>.</summary>
	public void StageExit(long sequence, EntityId occupant, Vector3 exitPosition) =>
		_staged.Add(new Staged(sequence, StagedKind.Exit, EntityId.Invalid, occupant, exitPosition, _staged.Count));

	/// <summary>
	/// Applies every staged request at the tick boundary, ordered by command sequence, then
	/// <see cref="EntityId.Packed"/> of the occupant (staging order only breaks exact ties), and clears the stage.
	/// Capacity reservation and membership change are atomic per request, so contention for the last slot
	/// always has the same winner. Returns one outcome per request, in application order.
	/// </summary>
	public IReadOnlyList<StagedOutcome> Commit(long tick)
	{
		var ordered = _staged.ToArray();
		_staged.Clear();
		Array.Sort(ordered, (a, b) =>
		{
			var c = a.Sequence.CompareTo(b.Sequence);
			if (c == 0)
			{
				c = a.Occupant.Packed.CompareTo(b.Occupant.Packed);
			}
			return c != 0 ? c : a.Order.CompareTo(b.Order);
		});
		var outcomes = new List<StagedOutcome>(ordered.Length);
		foreach (var request in ordered)
		{
			var container = request.Container;
			ContainmentResult result;
			if (request.Kind == StagedKind.Enter)
			{
				result = Enter(request.Container, request.Occupant);
			}
			else
			{
				container = ContainerOf(request.Occupant);
				result = Exit(request.Occupant, request.Position);
			}
			outcomes.Add(new StagedOutcome(tick, request.Sequence, request.Kind, container, request.Occupant, result));
		}
		return outcomes;
	}

	public ContainmentResult Enter(EntityId container, EntityId occupant)
	{
		var result = ValidateEnter(container, occupant, 0, out var cost);
		if (result == ContainmentResult.Ok)
		{
			AddOccupant(container, occupant, cost);
			Emit(ContainmentEventKind.Entered, container, occupant);
		}
		return result;
	}

	/// <summary>
	/// Enters <paramref name="occupants"/> in order and returns one result per item. With
	/// <paramref name="allOrNothing"/> nothing changes unless every item is valid (capacity counts the whole batch).
	/// </summary>
	public ContainmentResult[] EnterBatch(EntityId container, IReadOnlyList<EntityId> occupants, bool allOrNothing = false)
	{
		var results = new ContainmentResult[occupants.Count];
		var pending = new List<(EntityId Occupant, int Cost)>(occupants.Count);
		var pendingSlots = 0;
		var seen = new HashSet<EntityId>();
		var failed = false;
		for (var i = 0; i < occupants.Count; i++)
		{
			var cost = 0;
			results[i] = seen.Add(occupants[i])
				? ValidateEnter(container, occupants[i], pendingSlots, out cost)
				: ContainmentResult.DuplicateInBatch;
			if (results[i] == ContainmentResult.Ok)
			{
				pending.Add((occupants[i], cost));
				pendingSlots += cost;
			}
			else
			{
				failed = true;
			}
		}
		if (allOrNothing && failed)
		{
			for (var i = 0; i < results.Length; i++)
			{
				if (results[i] == ContainmentResult.Ok)
				{
					results[i] = ContainmentResult.BatchAborted;
				}
			}
			return results;
		}
		foreach (var (occupant, cost) in pending)
		{
			AddOccupant(container, occupant, cost);
			Emit(ContainmentEventKind.Entered, container, occupant);
		}
		return results;
	}

	/// <summary>
	/// A voluntary exit at <paramref name="exitPosition"/>. Returns <see cref="ContainmentResult.NotContained"/> when the
	/// entity is not inside anything and <see cref="ContainmentResult.ExitBlocked"/> (occupant stays inside) when the
	/// host rejects the position. On success the occupant is spatial again and the event carries the position.
	/// </summary>
	public ContainmentResult Exit(EntityId occupant, Vector3 exitPosition)
	{
		if (!_containerOf.TryGetValue(occupant, out var container))
		{
			return ContainmentResult.NotContained;
		}
		if (!_containers[container].Rules.ValidateExit(container, occupant, exitPosition))
		{
			return ContainmentResult.ExitBlocked;
		}
		RemoveOccupant(container, occupant);
		Emit(ContainmentEventKind.Exited, container, occupant, exitPosition);
		return ContainmentResult.Ok;
	}

	public ContainmentResult[] ExitBatch(IReadOnlyList<ExitRequest> requests)
	{
		var results = new ContainmentResult[requests.Count];
		for (var i = 0; i < requests.Count; i++)
		{
			results[i] = Exit(requests[i].Occupant, requests[i].Position);
		}
		return results;
	}

	/// <summary>Forced ejection of one occupant (host request). Same state change as <see cref="Exit"/> without the host veto; the host-suggested position (if valid) rides on the <see cref="ContainmentEventKind.Ejected"/> event.</summary>
	public ContainmentResult Eject(EntityId occupant)
	{
		if (!_containerOf.TryGetValue(occupant, out var container))
		{
			return ContainmentResult.NotContained;
		}
		var position = EjectPositionFor(container, occupant);
		RemoveOccupant(container, occupant);
		Emit(ContainmentEventKind.Ejected, container, occupant, position);
		return ContainmentResult.Ok;
	}

	/// <summary>Forced ejection of every occupant, in join order. Returns how many left.</summary>
	public int EjectAll(EntityId container)
	{
		if (!_containers.TryGetValue(container, out var state))
		{
			return 0;
		}
		var count = state.Occupants.Count;
		foreach (var occupant in state.Occupants.ToArray())
		{
			Eject(occupant);
		}
		return count;
	}

	/// <summary>Moves an occupant to another container atomically: on any failure it stays where it was.</summary>
	public ContainmentResult Transfer(EntityId occupant, EntityId destination)
	{
		if (!_containerOf.TryGetValue(occupant, out var source))
		{
			return ContainmentResult.NotContained;
		}
		if (source == destination)
		{
			return ContainmentResult.AlreadyContained;
		}
		var result = ValidateEnter(destination, occupant, 0, out var cost, ignoreMembership: true);
		if (result != ContainmentResult.Ok)
		{
			return result;
		}
		RemoveOccupant(source, occupant);
		AddOccupant(destination, occupant, cost);
		AddEvent(new ContainmentEvent(ContainmentEventKind.Transferred, source, occupant, destination));
		return ContainmentResult.Ok;
	}

	/// <summary>
	/// The entity was destroyed. As an occupant it leaves its container (<see cref="ContainmentEventKind.OccupantDestroyed"/>);
	/// as a container it is unregistered and its occupants are ejected or lost per its rules. Returns false when the
	/// ID was unknown, so repeated notifications are no-ops (exactly once).
	/// </summary>
	public bool NotifyDestroyed(EntityId id)
	{
		var known = false;
		if (_containerOf.TryGetValue(id, out var parent))
		{
			RemoveOccupant(parent, id);
			Emit(ContainmentEventKind.OccupantDestroyed, parent, id);
			known = true;
		}
		if (_containers.TryGetValue(id, out var state))
		{
			_containers.Remove(id);
			_containerOrder.Remove(id);
			Emit(ContainmentEventKind.ContainerDestroyed, id, EntityId.Invalid);
			var lose = state.Rules.OnContainerDestroyed == ContainerDestroyedOutcome.Destroy;
			foreach (var occupant in state.Occupants)
			{
				_containerOf.Remove(occupant);
			}
			foreach (var occupant in state.Occupants)
			{
				if (lose)
				{
					Emit(ContainmentEventKind.OccupantLost, id, occupant);
					NotifyDestroyed(occupant);
				}
				else
				{
					Emit(ContainmentEventKind.Ejected, id, occupant, EjectPositionFor(state, id, occupant));
				}
			}
			known = true;
		}
		return known;
	}

	/// <summary>Removes every registered container and occupant that is no longer alive (stale IDs). Returns how many IDs were removed.</summary>
	public int Sweep()
	{
		var dead = new List<EntityId>();
		foreach (var id in _containerOrder)
		{
			if (!_isAlive(id))
			{
				dead.Add(id);
			}
		}
		foreach (var kv in _containerOf)
		{
			if (!_isAlive(kv.Key))
			{
				dead.Add(kv.Key);
			}
		}
		var removed = 0;
		foreach (var id in dead)
		{
			if (NotifyDestroyed(id))
			{
				removed++;
			}
		}
		return removed;
	}

	private ContainmentResult ValidateEnter(EntityId container, EntityId occupant, int pendingSlots, out int cost, bool ignoreMembership = false)
	{
		cost = 0;
		if (!_containers.TryGetValue(container, out var state))
		{
			return ContainmentResult.UnknownContainer;
		}
		if (!_isAlive(container))
		{
			return ContainmentResult.StaleContainer;
		}
		if (!occupant.IsValid || !_isAlive(occupant))
		{
			return ContainmentResult.StaleOccupant;
		}
		if (occupant == container)
		{
			return ContainmentResult.SelfContainment;
		}
		if (!ignoreMembership && _containerOf.ContainsKey(occupant))
		{
			return ContainmentResult.AlreadyContained;
		}
		if (Encloses(occupant, container))
		{
			return ContainmentResult.WouldCreateCycle;
		}
		cost = state.Rules.SlotsFor(container, occupant);
		if (cost < 1)
		{
			return ContainmentResult.Rejected;
		}
		if ((long)state.UsedSlots + pendingSlots + cost > state.Rules.Capacity)
		{
			return ContainmentResult.CapacityExceeded;
		}
		return state.Rules.Accepts(container, occupant) ? ContainmentResult.Ok : ContainmentResult.Rejected;
	}

	/// <summary>True when <paramref name="outer"/> is (transitively) inside <paramref name="inner"/>.</summary>
	private bool Encloses(EntityId inner, EntityId outer)
	{
		var current = outer;
		while (_containerOf.TryGetValue(current, out var parent))
		{
			if (parent == inner)
			{
				return true;
			}
			current = parent;
		}
		return false;
	}

	private Vector3? EjectPositionFor(EntityId container, EntityId occupant) =>
		EjectPositionFor(_containers[container], container, occupant);

	private static Vector3? EjectPositionFor(Container state, EntityId container, EntityId occupant)
	{
		var position = state.Rules.EjectPosition(container, occupant);
		return position.HasValue && state.Rules.ValidateExit(container, occupant, position.Value) ? position : null;
	}

	private void AddOccupant(EntityId container, EntityId occupant, int cost)
	{
		var state = _containers[container];
		state.Occupants.Add(occupant);
		state.Cost[occupant] = cost;
		state.UsedSlots += cost;
		_containerOf[occupant] = container;
	}

	private void RemoveOccupant(EntityId container, EntityId occupant)
	{
		var state = _containers[container];
		state.Occupants.Remove(occupant);
		if (state.Cost.Remove(occupant, out var cost))
		{
			state.UsedSlots -= cost;
		}
		_containerOf.Remove(occupant);
	}

	private void Emit(ContainmentEventKind kind, EntityId container, EntityId occupant, Vector3? position = null) =>
		AddEvent(new ContainmentEvent(kind, container, occupant, EntityId.Invalid, position));

	private void AddEvent(ContainmentEvent e)
	{
		if (_events.Count >= _maxEvents)
		{
			DroppedEvents++;
			return;
		}
		_events.Add(e);
	}
}
