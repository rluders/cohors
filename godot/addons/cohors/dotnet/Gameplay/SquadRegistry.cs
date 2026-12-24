namespace Cohors.Gameplay;

using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using Cohors.Core;

/// <summary>
/// A squad's identity (C-19, M9-01): slot index plus generation, so an ID of a dissolved squad never
/// resolves to a later squad that reuses the slot. It is a value scoped to one <see cref="SquadRegistry"/>
/// and is independent of any scene Node.
/// </summary>
public readonly record struct SquadId(int Index, int Generation)
{
	public static readonly SquadId Invalid = new(-1, 0);

	public bool IsValid => Index >= 0 && Generation > 0;

	public override string ToString() => IsValid ? $"squad:{Index}:{Generation}" : "squad:invalid";
}

/// <summary>What a squad does when its last member leaves.</summary>
public enum EmptySquadPolicy
{
	/// <summary>The squad stays, with no members and no leader, until it is dissolved explicitly.</summary>
	Keep,

	/// <summary>The squad is dissolved at once and its <see cref="SquadId"/> goes stale.</summary>
	Dissolve,
}

public enum SquadFailure
{
	None,
	/// <summary>The squad ID is invalid, stale, or the squad was dissolved.</summary>
	UnknownSquad,
	/// <summary>The entity ID is the invalid sentinel.</summary>
	InvalidEntity,
	/// <summary>The entity is not live in the world (stale ID).</summary>
	StaleEntity,
	/// <summary>The entity already belongs to a squad; use a transfer to move it.</summary>
	AlreadyMember,
	/// <summary>The entity is not a member of the squad the change names.</summary>
	NotMember,
	/// <summary>A transfer targets the squad the entity is already in.</summary>
	SameSquad,
}

public enum SquadChangeKind { Add, Remove, Transfer, SetLeader }

/// <summary>One membership change of a batch. Build it with the factories.</summary>
public readonly record struct SquadChange(SquadChangeKind Kind, SquadId Squad, EntityId Member)
{
	/// <summary>Joins <paramref name="member"/> to <paramref name="squad"/>; it must belong to no squad.</summary>
	public static SquadChange Add(SquadId squad, EntityId member) => new(SquadChangeKind.Add, squad, member);

	/// <summary>Removes <paramref name="member"/> from <paramref name="squad"/>.</summary>
	public static SquadChange Remove(SquadId squad, EntityId member) => new(SquadChangeKind.Remove, squad, member);

	/// <summary>Moves <paramref name="member"/> from whichever squad holds it into <paramref name="toSquad"/>.</summary>
	public static SquadChange Transfer(EntityId member, SquadId toSquad) => new(SquadChangeKind.Transfer, toSquad, member);

	/// <summary>Designates <paramref name="member"/> leader; <see cref="EntityId.Invalid"/> asks the leader policy to elect.</summary>
	public static SquadChange SetLeader(SquadId squad, EntityId member) => new(SquadChangeKind.SetLeader, squad, member);
}

public readonly record struct SquadChangeFailure(int Index, SquadFailure Reason);

public enum SquadEventKind { Created, Dissolved, MemberAdded, MemberRemoved, LeaderChanged }

/// <summary>Why a member left a squad.</summary>
public enum SquadRemovalReason { None, Left, Transferred, Despawned, Dissolved }

/// <summary>
/// A membership transition. <see cref="Sequence"/> increases by one per event across the registry, so
/// replaying the same changes yields the same events with the same numbers. <see cref="Member"/> is the
/// member added/removed, or the new leader (<see cref="EntityId.Invalid"/> for none) on LeaderChanged.
/// </summary>
public readonly record struct SquadEvent(long Sequence, SquadEventKind Kind, SquadId Squad, EntityId Member, SquadRemovalReason Reason);

/// <summary>A member with its join sequence; members are ordered by it.</summary>
public readonly record struct SquadMember(EntityId Id, long JoinSequence);

/// <summary>An immutable copy of one squad at one moment. Later changes never alter it.</summary>
public sealed class SquadSnapshot
{
	internal SquadSnapshot(SquadId id, IReadOnlyList<SquadMember> members, EntityId leader)
	{
		Id = id;
		Members = members;
		Leader = leader;
	}

	public SquadId Id { get; }

	/// <summary>Members in join order (earliest first).</summary>
	public IReadOnlyList<SquadMember> Members { get; }

	/// <summary>The leader, or <see cref="EntityId.Invalid"/> when there is none.</summary>
	public EntityId Leader { get; }

	public int Count => Members.Count;

	public bool Contains(EntityId id)
	{
		foreach (var member in Members)
		{
			if (member.Id == id)
			{
				return true;
			}
		}
		return false;
	}
}

/// <summary>Chooses the leader when the current one leaves or an election is requested. Games may supply their own.</summary>
public interface ISquadLeaderPolicy
{
	/// <summary>
	/// A member of <paramref name="members"/> (live members only, never empty, join order) or <see cref="EntityId.Invalid"/>
	/// for no leader. An ID that is not in the list is treated as no choice and falls back to the earliest member.
	/// </summary>
	EntityId Elect(SquadId squad, IReadOnlyList<SquadMember> members);
}

/// <summary>The default policy: the earliest surviving join. Join sequences are unique, so there are no ties.</summary>
public sealed class EarliestJoinLeaderPolicy : ISquadLeaderPolicy
{
	public EntityId Elect(SquadId squad, IReadOnlyList<SquadMember> members) => members[0].Id;
}

/// <summary>The outcome of a batch. When <see cref="Applied"/> is false nothing changed and no event was produced.</summary>
public sealed class SquadBatchResult
{
	internal SquadBatchResult(bool applied, IReadOnlyList<SquadChangeFailure> failures, IReadOnlyList<SquadEvent> events)
	{
		Applied = applied;
		Failures = failures;
		Events = events;
	}

	public bool Applied { get; }

	/// <summary>Every change that was rejected, by index in the batch, in batch order.</summary>
	public IReadOnlyList<SquadChangeFailure> Failures { get; }

	/// <summary>The events the batch produced, in order; empty when it was rejected.</summary>
	public IReadOnlyList<SquadEvent> Events { get; }
}

/// <summary>
/// The squad membership kernel (C-19, M9-01): persistent logical groups of entity IDs for one world.
///
/// Invariants (see docs/squads.md):
/// <list type="bullet">
/// <item>An entity belongs to at most one squad. A squad holds IDs only; it owns no position, health or Node.</item>
/// <item>Members are ordered by join sequence, squads by index; the leader is optional metadata and is
/// always a member or <see cref="EntityId.Invalid"/>.</item>
/// <item>Every live squad ID resolves; a dissolved squad's ID is stale even after its slot is reused.</item>
/// <item>A batch is atomic: if any change is invalid, none applies. Events are numbered in one sequence.</item>
/// <item>A despawned or stale entity is removed by <see cref="Despawn(EntityId)"/> / <see cref="Prune"/>; the host
/// (for example the GDScript despawn adapter) calls them, the kernel does not watch the world.</item>
/// </list>
/// A squad is not a selection (transient, per player) and not a formation (spatial, C-11).
/// </summary>
public sealed class SquadRegistry
{
	private sealed class SquadData
	{
		public int Generation;
		public bool Live;
		public List<SquadMember> Members = new();
		public EntityId Leader = EntityId.Invalid;

		public SquadData Clone() => new()
		{
			Generation = Generation,
			Live = Live,
			Members = new List<SquadMember>(Members),
			Leader = Leader,
		};
	}

	private sealed class State
	{
		public List<SquadData> Slots = new();
		public List<int> Free = new();
		public Dictionary<EntityId, int> SquadOfMember = new();
		public long NextJoin = 1;

		public State Clone()
		{
			var copy = new State { NextJoin = NextJoin, Free = new List<int>(Free), SquadOfMember = new Dictionary<EntityId, int>(SquadOfMember) };
			foreach (var slot in Slots)
			{
				copy.Slots.Add(slot.Clone());
			}
			return copy;
		}
	}

	private readonly Func<EntityId, bool> _isLive;
	private readonly ISquadLeaderPolicy _leaderPolicy;
	private State _state = new();
	private List<SquadEvent> _pending = new();
	private long _nextEvent = 1;

	/// <param name="isLive">Whether an entity ID is live in the world (for example <c>EntityRegistryView.contains</c>); null treats every valid ID as live.</param>
	/// <param name="emptyPolicy">What happens to a squad that loses its last member.</param>
	/// <param name="leaderPolicy">Leader election; null elects the earliest surviving join.</param>
	public SquadRegistry(Func<EntityId, bool>? isLive = null, EmptySquadPolicy emptyPolicy = EmptySquadPolicy.Keep, ISquadLeaderPolicy? leaderPolicy = null)
	{
		_isLive = isLive ?? (_ => true);
		EmptyPolicy = emptyPolicy;
		_leaderPolicy = leaderPolicy ?? new EarliestJoinLeaderPolicy();
	}

	public EmptySquadPolicy EmptyPolicy { get; }

	/// <summary>Number of live squads.</summary>
	public int Count => _state.Slots.Count - _state.Free.Count;

	/// <summary>Increases whenever membership or a squad's existence changes.</summary>
	public long Version { get; private set; }

	public bool IsLive(EntityId id) => id.IsValid && _isLive(id);

	/// <summary>Creates an empty squad.</summary>
	public SquadId Create()
	{
		var events = new List<SquadEvent>();
		var id = CreateIn(_state, events);
		Commit(events);
		return id;
	}

	/// <summary>
	/// Dissolves a squad: every member leaves (reason Dissolved, in join order), then the squad ends.
	/// Returns false for an unknown or stale ID.
	/// </summary>
	public bool Dissolve(SquadId squad)
	{
		if (!Find(_state, squad, out _))
		{
			return false;
		}
		var events = new List<SquadEvent>();
		DissolveIn(_state, squad, events);
		Commit(events);
		return true;
	}

	public bool Contains(SquadId squad) => Find(_state, squad, out _);

	/// <summary>The squad holding <paramref name="member"/>, or false when it belongs to none. No scene traversal.</summary>
	public bool TryGetSquadOf(EntityId member, out SquadId squad)
	{
		if (_state.SquadOfMember.TryGetValue(member, out var index))
		{
			squad = new SquadId(index, _state.Slots[index].Generation);
			return true;
		}
		squad = SquadId.Invalid;
		return false;
	}

	/// <summary>An immutable copy of one squad, or null for an unknown or stale ID.</summary>
	public SquadSnapshot? Get(SquadId squad) => Find(_state, squad, out var data) ? Snapshot(squad, data) : null;

	/// <summary>Immutable copies of every live squad in index order.</summary>
	public IReadOnlyList<SquadSnapshot> Snapshot()
	{
		var result = new List<SquadSnapshot>(Count);
		for (var i = 0; i < _state.Slots.Count; i++)
		{
			var slot = _state.Slots[i];
			if (slot.Live)
			{
				result.Add(Snapshot(new SquadId(i, slot.Generation), slot));
			}
		}
		return result;
	}

	public SquadBatchResult Add(SquadId squad, EntityId member) => Apply(new[] { SquadChange.Add(squad, member) });

	public SquadBatchResult Remove(SquadId squad, EntityId member) => Apply(new[] { SquadChange.Remove(squad, member) });

	/// <summary>Atomic transfer: on failure the old membership is unchanged.</summary>
	public SquadBatchResult Transfer(EntityId member, SquadId toSquad) => Apply(new[] { SquadChange.Transfer(member, toSquad) });

	public SquadBatchResult SetLeader(SquadId squad, EntityId member) => Apply(new[] { SquadChange.SetLeader(squad, member) });

	/// <summary>
	/// Applies <paramref name="changes"/> in order as one operation. Each change sees the effect of the earlier
	/// ones. If any change is invalid the whole batch is rejected, nothing changes, and every failure is reported.
	/// </summary>
	public SquadBatchResult Apply(IReadOnlyList<SquadChange> changes)
	{
		var staged = _state.Clone();
		var events = new List<SquadEvent>();
		var failures = new List<SquadChangeFailure>();
		for (var i = 0; i < changes.Count; i++)
		{
			var failure = ApplyOne(staged, changes[i], events);
			if (failure != SquadFailure.None)
			{
				failures.Add(new SquadChangeFailure(i, failure));
			}
		}
		if (failures.Count > 0)
		{
			return new SquadBatchResult(false, failures, Array.Empty<SquadEvent>());
		}
		_state = staged;
		return new SquadBatchResult(true, failures, Commit(events));
	}

	/// <summary>Removes a despawned entity from its squad (reason Despawned). Returns false when it was in none.</summary>
	public bool Despawn(EntityId member)
	{
		var events = new List<SquadEvent>();
		if (!RemoveIn(_state, member, SquadRemovalReason.Despawned, events))
		{
			return false;
		}
		Commit(events);
		return true;
	}

	/// <summary>Removes several despawned entities in the order given. Returns how many were in a squad.</summary>
	public int Despawn(IReadOnlyList<EntityId> members)
	{
		var events = new List<SquadEvent>();
		var removed = 0;
		foreach (var member in members)
		{
			if (RemoveIn(_state, member, SquadRemovalReason.Despawned, events))
			{
				removed++;
			}
		}
		Commit(events);
		return removed;
	}

	/// <summary>
	/// Removes every member that is no longer live (reason Despawned), squads in index order and members in
	/// join order. The safety net for a host that missed a despawn. Returns the number removed.
	/// </summary>
	public int Prune()
	{
		var stale = new List<EntityId>();
		foreach (var slot in _state.Slots)
		{
			if (!slot.Live)
			{
				continue;
			}
			foreach (var member in slot.Members)
			{
				if (!_isLive(member.Id))
				{
					stale.Add(member.Id);
				}
			}
		}
		return Despawn(stale);
	}

	/// <summary>Takes the events produced since the last drain, in sequence order.</summary>
	public IReadOnlyList<SquadEvent> DrainEvents()
	{
		var drained = _pending;
		_pending = new List<SquadEvent>();
		return drained;
	}

	private SquadFailure ApplyOne(State state, SquadChange change, List<SquadEvent> events)
	{
		switch (change.Kind)
		{
			case SquadChangeKind.Add:
			{
				if (!Find(state, change.Squad, out var data))
				{
					return SquadFailure.UnknownSquad;
				}
				var invalid = CheckEntity(change.Member);
				if (invalid != SquadFailure.None)
				{
					return invalid;
				}
				if (state.SquadOfMember.ContainsKey(change.Member))
				{
					return SquadFailure.AlreadyMember;
				}
				AddTo(state, change.Squad, data, change.Member, events);
				return SquadFailure.None;
			}
			case SquadChangeKind.Remove:
			{
				if (!Find(state, change.Squad, out _))
				{
					return SquadFailure.UnknownSquad;
				}
				if (!state.SquadOfMember.TryGetValue(change.Member, out var index) || index != change.Squad.Index)
				{
					return SquadFailure.NotMember;
				}
				RemoveIn(state, change.Member, SquadRemovalReason.Left, events);
				return SquadFailure.None;
			}
			case SquadChangeKind.Transfer:
			{
				if (!Find(state, change.Squad, out var target))
				{
					return SquadFailure.UnknownSquad;
				}
				var invalid = CheckEntity(change.Member);
				if (invalid != SquadFailure.None)
				{
					return invalid;
				}
				if (!state.SquadOfMember.TryGetValue(change.Member, out var from))
				{
					return SquadFailure.NotMember;
				}
				if (from == change.Squad.Index)
				{
					return SquadFailure.SameSquad;
				}
				// Leave the source without dissolving it, join the target, then dissolve an empty source (EmptySquadPolicy.Dissolve),
				// so the member always lands before its old squad can end.
				RemoveIn(state, change.Member, SquadRemovalReason.Transferred, events, dissolveIfEmpty: false);
				var source = state.Slots[from];
				AddTo(state, change.Squad, target, change.Member, events);
				DissolveIfEmpty(state, new SquadId(from, source.Generation), events);
				return SquadFailure.None;
			}
			default:
			{
				if (!Find(state, change.Squad, out var data))
				{
					return SquadFailure.UnknownSquad;
				}
				if (change.Member.IsValid && !data.Members.Exists(m => m.Id == change.Member))
				{
					return SquadFailure.NotMember;
				}
				var leader = change.Member.IsValid ? change.Member : Elect(change.Squad, data);
				SetLeaderIn(change.Squad, data, leader, events);
				return SquadFailure.None;
			}
		}
	}

	private SquadFailure CheckEntity(EntityId member)
	{
		if (!member.IsValid)
		{
			return SquadFailure.InvalidEntity;
		}
		return _isLive(member) ? SquadFailure.None : SquadFailure.StaleEntity;
	}

	private static SquadId CreateIn(State state, List<SquadEvent> events)
	{
		int index;
		if (state.Free.Count > 0)
		{
			index = state.Free[^1];
			state.Free.RemoveAt(state.Free.Count - 1);
			var reused = state.Slots[index];
			reused.Generation = reused.Generation == int.MaxValue ? 1 : reused.Generation + 1;
			reused.Live = true;
		}
		else
		{
			index = state.Slots.Count;
			state.Slots.Add(new SquadData { Generation = 1, Live = true });
		}
		var id = new SquadId(index, state.Slots[index].Generation);
		events.Add(new SquadEvent(0, SquadEventKind.Created, id, EntityId.Invalid, SquadRemovalReason.None));
		return id;
	}

	private static bool Find(State state, SquadId squad, out SquadData data)
	{
		if (squad.IsValid && squad.Index < state.Slots.Count)
		{
			data = state.Slots[squad.Index];
			return data.Live && data.Generation == squad.Generation;
		}
		data = null!;
		return false;
	}

	private void AddTo(State state, SquadId squad, SquadData data, EntityId member, List<SquadEvent> events)
	{
		data.Members.Add(new SquadMember(member, state.NextJoin++));
		state.SquadOfMember[member] = squad.Index;
		events.Add(new SquadEvent(0, SquadEventKind.MemberAdded, squad, member, SquadRemovalReason.None));
		if (!data.Leader.IsValid)
		{
			SetLeaderIn(squad, data, Elect(squad, data), events);
		}
	}

	private bool RemoveIn(State state, EntityId member, SquadRemovalReason reason, List<SquadEvent> events, bool dissolveIfEmpty = true)
	{
		if (!state.SquadOfMember.TryGetValue(member, out var index))
		{
			return false;
		}
		var data = state.Slots[index];
		var squad = new SquadId(index, data.Generation);
		data.Members.RemoveAll(m => m.Id == member);
		state.SquadOfMember.Remove(member);
		events.Add(new SquadEvent(0, SquadEventKind.MemberRemoved, squad, member, reason));
		if (data.Leader == member)
		{
			SetLeaderIn(squad, data, Elect(squad, data), events);
		}
		if (dissolveIfEmpty)
		{
			DissolveIfEmpty(state, squad, events);
		}
		return true;
	}

	private void DissolveIfEmpty(State state, SquadId squad, List<SquadEvent> events)
	{
		if (EmptyPolicy == EmptySquadPolicy.Dissolve && Find(state, squad, out var data) && data.Members.Count == 0)
		{
			DissolveIn(state, squad, events);
		}
	}

	private static void DissolveIn(State state, SquadId squad, List<SquadEvent> events)
	{
		var data = state.Slots[squad.Index];
		foreach (var member in data.Members)
		{
			state.SquadOfMember.Remove(member.Id);
			events.Add(new SquadEvent(0, SquadEventKind.MemberRemoved, squad, member.Id, SquadRemovalReason.Dissolved));
		}
		data.Members.Clear();
		if (data.Leader.IsValid)
		{
			data.Leader = EntityId.Invalid;
			events.Add(new SquadEvent(0, SquadEventKind.LeaderChanged, squad, EntityId.Invalid, SquadRemovalReason.None));
		}
		data.Live = false;
		state.Free.Add(squad.Index);
		events.Add(new SquadEvent(0, SquadEventKind.Dissolved, squad, EntityId.Invalid, SquadRemovalReason.None));
	}

	private static void SetLeaderIn(SquadId squad, SquadData data, EntityId leader, List<SquadEvent> events)
	{
		if (data.Leader == leader)
		{
			return;
		}
		data.Leader = leader;
		events.Add(new SquadEvent(0, SquadEventKind.LeaderChanged, squad, leader, SquadRemovalReason.None));
	}

	private EntityId Elect(SquadId squad, SquadData data)
	{
		if (data.Members.Count == 0)
		{
			return EntityId.Invalid;
		}
		// Only live members can lead; the policy sees them in join order. None live means no leader.
		var live = data.Members.FindAll(m => _isLive(m.Id));
		if (live.Count == 0)
		{
			return EntityId.Invalid;
		}
		var chosen = _leaderPolicy.Elect(squad, live);
		return live.Exists(m => m.Id == chosen) ? chosen : live[0].Id;
	}

	private static SquadSnapshot Snapshot(SquadId id, SquadData data) =>
		new(id, new ReadOnlyCollection<SquadMember>(data.Members.ToArray()), data.Leader);

	/// <summary>Numbers the events, records them as pending and returns them.</summary>
	private List<SquadEvent> Commit(List<SquadEvent> events)
	{
		for (var i = 0; i < events.Count; i++)
		{
			events[i] = events[i] with { Sequence = _nextEvent++ };
		}
		if (events.Count > 0)
		{
			Version++;
			_pending.AddRange(events);
		}
		return events;
	}
}
