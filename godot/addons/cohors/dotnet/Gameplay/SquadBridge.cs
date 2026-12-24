#pragma warning disable IDE1006 // Method and signal names are snake_case so GDScript can use them.
namespace Cohors.Gameplay;

using Godot;
using Cohors.Core;
using Cohors.Formation;

/// <summary>
/// GDScript-facing handle on one squad of a <see cref="SquadRegistry"/> (C-19, issue #211). Membership, leader
/// succession and fan-out rules stay in <see cref="SquadRegistry"/> and <see cref="SquadOrders"/>; this class
/// converts IDs and positions and turns the registry's membership events into signals. Orders are delivered as
/// <c>move_requested</c> / <c>attack_requested</c> signals (one per live member), so the host decides how a member obeys.
/// <c>SquadBridge.new()</c> makes a standalone squad on a private registry. A handle from
/// <see cref="SquadRegistryBridge.create_squad"/> shares that registry with its other squads, so an entity is in at
/// most one of them; liveness, the despawn adapter and transfers then belong to the <see cref="SquadRegistryBridge"/>.
/// A member marked down by <c>set_alive</c> cannot lead and cannot join. Once its squad is dissolved the handle is
/// stale: it is empty, and it accepts no member and issues no order.
/// </summary>
[GlobalClass]
public partial class SquadBridge : RefCounted
{
	[Signal] public delegate void member_addedEventHandler(long squad, long member);
	[Signal] public delegate void member_removedEventHandler(long squad, long member);
	/// <summary><c>leader</c> is <c>EntityId.INVALID</c> when the squad has none.</summary>
	[Signal] public delegate void leader_changedEventHandler(long squad, long leader);
	[Signal] public delegate void order_issuedEventHandler(long squad, string kind, int recipients);
	[Signal] public delegate void move_requestedEventHandler(long member, Vector2 destination);
	[Signal] public delegate void attack_requestedEventHandler(long member, long target);

	private readonly SquadRegistryBridge _owner;
	private readonly bool _shared;
	private SquadId _squad;
	private int _id;

	public SquadBridge()
	{
		_owner = new SquadRegistryBridge();
		_squad = _owner.CreateFor(this);
	}

	internal SquadBridge(SquadRegistryBridge owner, int id)
	{
		_owner = owner;
		_shared = true;
		_id = id;
		_squad = _owner.CreateFor(this);
	}

	/// <summary>
	/// Starts an empty squad labelled <paramref name="id"/>: the old squad is dissolved and a new empty one is created
	/// in the same registry. A standalone squad also forgets its <c>set_alive</c> marks (a shared registry keeps them).
	/// </summary>
	public void configure(int id)
	{
		if (_shared)
		{
			// Other squads and listeners of the shared registry see the old squad end.
			_owner.dissolve(get_squad());
		}
		else
		{
			// A standalone squad restarts silently, as if new.
			_owner.Registry.Dissolve(_squad);
			_owner.Registry.DrainEvents();
			_owner.ClearLiveness();
		}
		_id = id;
		_squad = _owner.CreateFor(this);
	}

	/// <summary>The packed squad ID in the registry (see <see cref="SquadRegistryBridge"/>), for transfers and batches.</summary>
	public long get_squad() => SquadRegistryBridge.Pack(_squad);

	/// <summary>False once the squad was dissolved.</summary>
	public bool is_valid() => _owner.Registry.Contains(_squad);

	/// <summary>The registry face this squad lives in (a private one for a standalone squad).</summary>
	public SquadRegistryBridge get_registry() => _owner;

	/// <summary>Despawn adapter of the squad's registry; see <see cref="SquadRegistryBridge.bind_entity_events"/>.</summary>
	public bool bind_entity_events(GodotObject channel) => _owner.bind_entity_events(channel);

	public void unbind_entity_events() => _owner.unbind_entity_events();

	/// <summary>Marks a member alive or not in the squad's registry; orders skip members that are not alive (liveness is the host's, for example from a damage model).</summary>
	public void set_alive(long member, bool alive) => _owner.set_alive(member, alive);

	private sealed class SignalSink : ISquadOrderSink
	{
		private readonly SquadBridge _owner;
		public SignalSink(SquadBridge owner) => _owner = owner;

		public bool Move(EntityId member, PlanePoint destination)
		{
			_owner.EmitSignal(SignalName.move_requested, member.ToGodot(), new Vector2(destination.X, destination.Y));
			return true;
		}

		public bool Attack(EntityId member, EntityId target)
		{
			_owner.EmitSignal(SignalName.attack_requested, member.ToGodot(), target.ToGodot());
			return true;
		}
	}

	private SquadSnapshot? Current => _owner.Registry.Get(_squad);

	public int get_id() => _id;
	public long get_leader() => (Current?.Leader ?? EntityId.Invalid).ToGodot();
	public int get_size() => Current?.Count ?? 0;
	public bool contains(long member) => Current?.Contains(EntityId.FromGodot(member)) ?? false;

	/// <summary>Members in join order.</summary>
	public long[] get_members()
	{
		var current = Current;
		if (current == null)
		{
			return System.Array.Empty<long>();
		}
		var result = new long[current.Count];
		for (var i = 0; i < result.Length; i++)
		{
			result[i] = current.Members[i].Id.ToGodot();
		}
		return result;
	}

	/// <summary>Joins a live entity that is in no squad of the registry. Use the registry's <c>transfer</c> to move a member between squads.</summary>
	public bool add(long member) => _owner.Flush(_owner.Registry.Add(_squad, EntityId.FromGodot(member)).Applied);
	public bool remove(long member) => _owner.Flush(_owner.Registry.Remove(_squad, EntityId.FromGodot(member)).Applied);

	/// <summary>Removes a despawned entity from whichever squad of the registry holds it.</summary>
	public bool notify_destroyed(long member) => _owner.notify_destroyed(member);

	/// <summary>
	/// Sends each live member to its slot (<paramref name="slots"/> are world points; members without a slot
	/// go to <paramref name="anchor"/>). <paramref name="positions"/> maps member ID to its Vector2 ground
	/// position (a missing member counts as the origin). Returns the recipients; 0 for a stale handle.
	/// </summary>
	public int issue_move(Vector2 anchor, Vector2[] slots, Godot.Collections.Dictionary positions)
	{
		var current = Current;
		if (current == null)
		{
			return 0;
		}
		var points = new PlanePoint[slots.Length];
		for (var i = 0; i < slots.Length; i++)
		{
			points[i] = new PlanePoint(slots[i].X, slots[i].Y);
		}
		var result = SquadOrders.Move(current, _owner.IsAlive, new SignalSink(this), new PlanePoint(anchor.X, anchor.Y), points, member =>
		{
			var p = positions.TryGetValue(member.ToGodot(), out var v) ? v.AsVector2() : Vector2.Zero;
			return new PlanePoint(p.X, p.Y);
		});
		return Ordered(result);
	}

	/// <summary>Orders every live member to attack <paramref name="target"/>. Returns the recipients; 0 for a stale handle.</summary>
	public int issue_attack(long target)
	{
		var current = Current;
		return current == null ? 0 : Ordered(SquadOrders.Attack(current, _owner.IsAlive, new SignalSink(this), EntityId.FromGodot(target)));
	}

	private int Ordered(SquadOrderResult result)
	{
		var recipients = result.Accepted.Count;
		EmitSignal(SignalName.order_issued, _id, result.Kind, recipients);
		return recipients;
	}

	internal void OnMemberAdded(long member) => EmitSignal(SignalName.member_added, _id, member);
	internal void OnMemberRemoved(long member) => EmitSignal(SignalName.member_removed, _id, member);
	internal void OnLeaderChanged(long leader) => EmitSignal(SignalName.leader_changed, _id, leader);
}
