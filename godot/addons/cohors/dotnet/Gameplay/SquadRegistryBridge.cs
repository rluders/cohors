#pragma warning disable IDE1006 // Method and signal names are snake_case so GDScript can use them.
namespace Cohors.Gameplay;

using System;
using System.Collections.Generic;
using Godot;
using Cohors.Core;

/// <summary>
/// GDScript face over one shared <see cref="SquadRegistry"/> (C-19, M9-01): every squad created here lives in the
/// same registry, so the one-squad-per-entity rule, atomic transfer and batches hold across all of them.
/// <see cref="create_squad"/> returns a <see cref="SquadBridge"/> handle per squad for membership and orders; this
/// class owns liveness (<see cref="set_alive"/>), the despawn adapter, transfers, batches and dissolution.
/// Squads cross to GDScript as packed <c>int</c>s (<see cref="SquadBridge.get_squad"/>); <c>0</c> is no squad.
/// Membership events arrive as signals on this object and on the squad's handle, in sequence order.
/// </summary>
[GlobalClass]
public partial class SquadRegistryBridge : RefCounted
{
	/// <summary>The packed value of <see cref="SquadId.Invalid"/> (<c>0</c> in GDScript).</summary>
	internal const long INVALID = 0;

	[Signal] public delegate void squad_createdEventHandler(long squad);
	[Signal] public delegate void squad_dissolvedEventHandler(long squad);
	[Signal] public delegate void member_addedEventHandler(long squad, long member);
	/// <summary><c>reason</c> is <c>left</c>, <c>transferred</c>, <c>despawned</c> or <c>dissolved</c>.</summary>
	[Signal] public delegate void member_removedEventHandler(long squad, long member, string reason);
	/// <summary><c>leader</c> is <c>EntityId.INVALID</c> when the squad has none.</summary>
	[Signal] public delegate void leader_changedEventHandler(long squad, long leader);

	private readonly HashSet<EntityId> _down = new();
	private readonly Dictionary<SquadId, WeakReference<SquadBridge>> _handles = new();
	private readonly SquadRegistry _registry;
	private readonly Callable _listener;
	private GodotObject? _channel;

	public SquadRegistryBridge()
	{
		_registry = new SquadRegistry(IsAlive);
		_listener = Callable.From<GodotObject>(OnEntityEvent);
	}

	internal SquadRegistry Registry => _registry;

	internal bool IsAlive(EntityId member) => !_down.Contains(member);

	internal void ClearLiveness() => _down.Clear();

	internal static long Pack(SquadId squad) =>
		squad.IsValid ? ((long)squad.Generation << 32) | (uint)squad.Index : INVALID;

	internal static SquadId Unpack(long value)
	{
		var generation = value >> 32;
		var index = value & 0xFFFFFFFF;
		return generation is > 0 and <= int.MaxValue && index <= int.MaxValue
			? new SquadId((int)index, (int)generation)
			: SquadId.Invalid;
	}

	/// <summary>Creates an empty squad and returns its handle. <paramref name="id"/> is the label its signals carry.</summary>
	public SquadBridge create_squad(int id = 0) => new(this, id);

	internal SquadId CreateFor(SquadBridge handle)
	{
		var squad = _registry.Create();
		_handles[squad] = new WeakReference<SquadBridge>(handle);
		Flush(true);
		return squad;
	}

	/// <summary>Dissolves a squad: every member leaves (reason <c>dissolved</c>) and its ID goes stale. False for an unknown or stale squad.</summary>
	public bool dissolve(long squad) => Flush(_registry.Dissolve(Unpack(squad)));

	public bool has_squad(long squad) => _registry.Contains(Unpack(squad));

	/// <summary>Live squads in index order.</summary>
	public long[] get_squads()
	{
		var snapshot = _registry.Snapshot();
		var result = new long[snapshot.Count];
		for (var i = 0; i < result.Length; i++)
		{
			result[i] = Pack(snapshot[i].Id);
		}
		return result;
	}

	/// <summary>The squad holding <paramref name="member"/>, or <c>0</c> when it is in none.</summary>
	public long squad_of(long member) =>
		_registry.TryGetSquadOf(EntityId.FromGodot(member), out var squad) ? Pack(squad) : INVALID;

	/// <summary>Marks a member alive or not (liveness is the host's). A member that is not alive cannot join or lead and gets no orders.</summary>
	public void set_alive(long member, bool alive)
	{
		var id = EntityId.FromGodot(member);
		if (alive)
		{
			_down.Remove(id);
		}
		else
		{
			_down.Add(id);
		}
	}

	/// <summary>Atomic transfer of <paramref name="member"/> into <paramref name="to_squad"/>; on failure its old membership is unchanged.</summary>
	public bool transfer(long member, long to_squad) =>
		Flush(_registry.Transfer(EntityId.FromGodot(member), Unpack(to_squad)).Applied);

	/// <summary>Removes a despawned entity from its squad (reason <c>despawned</c>). False when it was in none.</summary>
	public bool notify_destroyed(long member) => Flush(_registry.Despawn(EntityId.FromGodot(member)));

	/// <summary>
	/// Applies a batch atomically. Each change is a Dictionary with <c>op</c> (<c>add</c>, <c>remove</c>, <c>transfer</c>
	/// or <c>set_leader</c>), <c>squad</c> (packed; the target squad for a transfer) and <c>member</c>
	/// (<c>EntityId.INVALID</c> in <c>set_leader</c> re-elects). Returns the failures as <c>{index, reason}</c>
	/// Dictionaries in batch order (an entry that is not a Dictionary or names no known op is <c>unknown_op</c>); when it is not empty nothing changed and no signal was emitted.
	/// </summary>
	public Godot.Collections.Array apply(Godot.Collections.Array changes)
	{
		var failures = new Godot.Collections.Array();
		var batch = new List<SquadChange>(changes.Count);
		for (var i = 0; i < changes.Count; i++)
		{
			var change = changes[i].VariantType == Variant.Type.Dictionary ? changes[i].AsGodotDictionary() : new Godot.Collections.Dictionary();
			var squad = Unpack(change.TryGetValue("squad", out var s) ? s.AsInt64() : INVALID);
			var member = EntityId.FromGodot(change.TryGetValue("member", out var m) ? m.AsInt64() : EntityId.Invalid.ToGodot());
			var op = change.TryGetValue("op", out var o) ? o.AsString() : "";
			switch (op)
			{
				case "add": batch.Add(SquadChange.Add(squad, member)); break;
				case "remove": batch.Add(SquadChange.Remove(squad, member)); break;
				case "transfer": batch.Add(SquadChange.Transfer(member, squad)); break;
				case "set_leader": batch.Add(SquadChange.SetLeader(squad, member)); break;
				default:
					failures.Add(new Godot.Collections.Dictionary { { "index", i }, { "reason", "unknown_op" } });
					break;
			}
		}
		if (failures.Count > 0)
		{
			return failures;
		}
		var result = _registry.Apply(batch);
		foreach (var failure in result.Failures)
		{
			failures.Add(new Godot.Collections.Dictionary { { "index", failure.Index }, { "reason", FailureName(failure.Reason) } });
		}
		Flush(result.Applied);
		return failures;
	}

	/// <summary>
	/// Despawn adapter: subscribes to an <c>EventChannel</c> (the one assigned to <c>EntityRegistry.events</c>) and
	/// removes a member from its squad when <c>entity_despawned</c> names it, so a despawned entity never leaves a
	/// stale membership. Returns false when the channel is null or refuses the subscription.
	/// </summary>
	public bool bind_entity_events(GodotObject channel)
	{
		unbind_entity_events();
		if (channel == null || !(bool)channel.Call("subscribe", _listener))
		{
			return false;
		}
		_channel = channel;
		return true;
	}

	public void unbind_entity_events()
	{
		if (_channel != null && GodotObject.IsInstanceValid(_channel))
		{
			_channel.Call("unsubscribe", _listener);
		}
		_channel = null;
	}

	private void OnEntityEvent(GodotObject gameEvent)
	{
		if ((StringName)gameEvent.Get("name") == "entity_despawned")
		{
			notify_destroyed((long)gameEvent.Get("subject"));
		}
	}

	internal static string FailureName(SquadFailure failure) => failure switch
	{
		SquadFailure.UnknownSquad => "unknown_squad",
		SquadFailure.InvalidEntity => "invalid_entity",
		SquadFailure.StaleEntity => "stale_entity",
		SquadFailure.AlreadyMember => "already_member",
		SquadFailure.NotMember => "not_member",
		SquadFailure.SameSquad => "same_squad",
		_ => "",
	};

	private static string ReasonName(SquadRemovalReason reason) => reason switch
	{
		SquadRemovalReason.Left => "left",
		SquadRemovalReason.Transferred => "transferred",
		SquadRemovalReason.Despawned => "despawned",
		SquadRemovalReason.Dissolved => "dissolved",
		_ => "",
	};

	/// <summary>Emits the registry's pending events as signals here and on the squad's handle, in sequence order.</summary>
	internal bool Flush(bool result)
	{
		foreach (var e in _registry.DrainEvents())
		{
			var squad = Pack(e.Squad);
			var member = e.Member.ToGodot();
			SquadBridge? handle = null;
			if (_handles.TryGetValue(e.Squad, out var weak) && !weak.TryGetTarget(out handle))
			{
				_handles.Remove(e.Squad);
			}
			switch (e.Kind)
			{
				case SquadEventKind.Created:
					EmitSignal(SignalName.squad_created, squad);
					break;
				case SquadEventKind.Dissolved:
					_handles.Remove(e.Squad);
					EmitSignal(SignalName.squad_dissolved, squad);
					break;
				case SquadEventKind.MemberAdded:
					EmitSignal(SignalName.member_added, squad, member);
					handle?.OnMemberAdded(member);
					break;
				case SquadEventKind.MemberRemoved:
					EmitSignal(SignalName.member_removed, squad, member, ReasonName(e.Reason));
					handle?.OnMemberRemoved(member);
					break;
				case SquadEventKind.LeaderChanged:
					EmitSignal(SignalName.leader_changed, squad, member);
					handle?.OnLeaderChanged(member);
					break;
			}
		}
		return result;
	}
}
