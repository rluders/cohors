#pragma warning disable IDE1006 // Method and signal names are snake_case so GDScript can use them.
namespace Cohors.Gameplay;

using System.Text;
using Godot;
using Cohors.Core;

/// <summary>
/// GDScript-facing handle on one <see cref="ContainmentRegistry"/> (M9-02). Membership, capacity, exit validation
/// and destruction outcomes stay in the registry and its rules; this class converts IDs and positions and turns
/// the registry's events into signals. Containers are registered as plain containers, transports
/// (<see cref="TransportRules"/>) or buildings (<see cref="GarrisonRules"/>); positions are Vector3 (2D hosts
/// pass z = 0). Selection, vision and attack components take this bridge as their <c>containment</c> and drop
/// contained entities with <see cref="is_spatial"/> / <see cref="get_contained"/>. Hiding or reparenting the
/// occupant's Node is the host's job: react to <c>occupant_entered</c> and <c>occupant_left</c>.
/// Operations return "" on success, otherwise the failure in snake_case ("capacity_exceeded", "exit_blocked"...).
/// Callbacks must be bound methods (<c>_exit_point</c>, <c>obj.method</c>): a GDScript lambda, or a callable without
/// a valid object, cannot be called later, so it is refused with <c>push_error</c> (#492).
/// </summary>
[GlobalClass]
public partial class ContainmentBridge : RefCounted
{
	[Signal] public delegate void occupant_enteredEventHandler(long container, long occupant);

	/// <summary>
	/// <c>kind</c> is "exited", "ejected", "destroyed" (the occupant was destroyed) or "lost" (destroyed with its
	/// container; the host destroys it). <c>position</c> is the validated exit or ejection position, or null when
	/// the host places the occupant.
	/// </summary>
	[Signal] public delegate void occupant_leftEventHandler(long container, long occupant, string kind, Variant position);

	[Signal] public delegate void container_destroyedEventHandler(long container);

	private readonly ContainmentRegistry _registry = new();
	private Callable _acceptance;
	private Callable _passable;
	private bool _hasAcceptance;
	private bool _hasPassable;
	private GodotObject? _channel;
	private readonly Callable _listener;

	public ContainmentBridge() => _listener = Callable.From<GodotObject>(OnEntityEvent);

	/// <summary>
	/// <c>func(container: int, occupant: int) -> bool</c> deciding who may enter, for containers registered after
	/// this call (ownership, faction, unit kind). Without it everyone is accepted. False, keeping the previous one,
	/// when it is not a bound method.
	/// </summary>
	public bool set_acceptance(Callable acceptance)
	{
		if (!BoundCallable.Check(acceptance, "ContainmentBridge.set_acceptance", "acceptance", "rules.can_enter"))
		{
			return false;
		}
		_acceptance = acceptance;
		_hasAcceptance = true;
		return true;
	}

	/// <summary>
	/// <c>func(position: Vector3) -> bool</c>: whether an occupant can stand there, for transports and buildings
	/// registered after this call. Without it every position in range is accepted. False, keeping the previous one,
	/// when it is not a bound method.
	/// </summary>
	public bool set_passable(Callable passable)
	{
		if (!BoundCallable.Check(passable, "ContainmentBridge.set_passable", "passable check", "navigation.is_passable"))
		{
			return false;
		}
		_passable = passable;
		_hasPassable = true;
		return true;
	}

	/// <summary>A container whose exits are always valid. <paramref name="suspend_occupants"/> marks occupants Suspended; <paramref name="destroy_occupants"/> loses them with the container instead of ejecting them.</summary>
	public bool register_container(long container, int capacity, bool suspend_occupants, bool destroy_occupants) =>
		_registry.RegisterContainer(EntityId.FromGodot(container), new ContainmentRules
		{
			Capacity = capacity,
			OccupantMode = suspend_occupants ? OccupantMode.Suspended : OccupantMode.Active,
			OnContainerDestroyed = destroy_occupants ? ContainerDestroyedOutcome.Destroy : ContainerDestroyedOutcome.Eject,
			Acceptance = Acceptance(),
		});

	/// <summary>
	/// A transport: Suspended cargo that unloads within <paramref name="unload_radius"/> of <paramref name="position"/>
	/// (<c>func(container: int) -> Vector3</c>, or null when the transport cannot unload). False, registering nothing,
	/// when <paramref name="position"/> is not a bound method.
	/// </summary>
	public bool register_transport(long container, int capacity, float unload_radius, Callable position, bool destroy_occupants) =>
		BoundCallable.Check(position, "ContainmentBridge.register_transport", "position", "truck.unload_point") &&
		_registry.RegisterContainer(EntityId.FromGodot(container), new TransportRules
		{
			Capacity = capacity,
			ExitRadius = unload_radius,
			OnContainerDestroyed = destroy_occupants ? ContainerDestroyedOutcome.Destroy : ContainerDestroyedOutcome.Eject,
			Position = Anchor(position),
			Acceptance = Acceptance(),
			IsPassable = Passable(),
		});

	/// <summary>
	/// A building (garrison): Active occupants that leave within <paramref name="exit_radius"/> of
	/// <paramref name="exit_point"/> (<c>func(container: int) -> Vector3</c>, or null when it has no exit). False,
	/// registering nothing, when <paramref name="exit_point"/> is not a bound method.
	/// </summary>
	public bool register_garrison(long container, int capacity, float exit_radius, Callable exit_point, bool destroy_occupants) =>
		BoundCallable.Check(exit_point, "ContainmentBridge.register_garrison", "exit point", "bunker.exit_point") &&
		_registry.RegisterContainer(EntityId.FromGodot(container), new GarrisonRules
		{
			Capacity = capacity,
			ExitRadius = exit_radius,
			OnContainerDestroyed = destroy_occupants ? ContainerDestroyedOutcome.Destroy : ContainerDestroyedOutcome.Eject,
			ExitPoint = Anchor(exit_point),
			Acceptance = Acceptance(),
			IsPassable = Passable(),
		});

	public string enter(long container, long occupant) =>
		Flush(_registry.Enter(EntityId.FromGodot(container), EntityId.FromGodot(occupant)));

	public string exit(long occupant, Vector3 position) => Flush(_registry.Exit(EntityId.FromGodot(occupant), position));

	public string eject(long occupant) => Flush(_registry.Eject(EntityId.FromGodot(occupant)));

	/// <summary>The entity was destroyed (as an occupant or a container). False when it was unknown.</summary>
	public bool notify_destroyed(long id)
	{
		var known = _registry.NotifyDestroyed(EntityId.FromGodot(id));
		Flush(ContainmentResult.Ok);
		return known;
	}

	/// <summary>False while the entity is inside a container: selection, vision and targeting skip it.</summary>
	public bool is_spatial(long id) => _registry.IsSpatial(EntityId.FromGodot(id));

	public bool is_contained(long id) => _registry.IsContained(EntityId.FromGodot(id));

	public bool is_suspended(long id) => _registry.IsSuspended(EntityId.FromGodot(id));

	public bool is_container(long id) => _registry.IsContainer(EntityId.FromGodot(id));

	/// <summary>The container holding <paramref name="occupant"/>, or <c>EntityId.INVALID</c>.</summary>
	public long container_of(long occupant) => _registry.ContainerOf(EntityId.FromGodot(occupant)).ToGodot();

	/// <summary>Occupants in join order; empty for an unknown container.</summary>
	public long[] get_occupants(long container)
	{
		var snapshot = _registry.Snapshot(EntityId.FromGodot(container));
		if (snapshot == null)
		{
			return System.Array.Empty<long>();
		}
		var ids = new long[snapshot.Occupants.Count];
		for (var i = 0; i < ids.Length; i++)
		{
			ids[i] = snapshot.Occupants[i].ToGodot();
		}
		return ids;
	}

	/// <summary>Every contained entity, containers in registration order and occupants in join order: one boundary call per tick for per-frame filters.</summary>
	public long[] get_contained()
	{
		var all = _registry.SnapshotAll();
		var count = 0;
		foreach (var snapshot in all)
		{
			count += snapshot.Occupants.Count;
		}
		var ids = new long[count];
		var i = 0;
		foreach (var snapshot in all)
		{
			foreach (var occupant in snapshot.Occupants)
			{
				ids[i++] = occupant.ToGodot();
			}
		}
		return ids;
	}

	/// <summary>Slots still free, or -1 for an unknown container.</summary>
	public int free_slots(long container) => _registry.FreeSlots(EntityId.FromGodot(container));

	/// <summary>
	/// Despawn adapter: subscribes to an <c>EventChannel</c> (the one assigned to <c>EntityRegistry.events</c>) and
	/// calls <see cref="notify_destroyed"/> when <c>entity_despawned</c> names an entity, so no stale occupant or
	/// container is left. Returns false when the channel is null or refuses the subscription.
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

	private System.Func<EntityId, EntityId, bool>? Acceptance()
	{
		if (!_hasAcceptance)
		{
			return null;
		}
		var callable = _acceptance;
		return (container, occupant) => callable.Call(container.ToGodot(), occupant.ToGodot()).AsBool();
	}

	private System.Func<Vector3, bool>? Passable()
	{
		if (!_hasPassable)
		{
			return null;
		}
		var callable = _passable;
		return position => callable.Call(position).AsBool();
	}

	/// <summary>The host's anchor callback; anything but a Vector3 or Vector2 (null included) means no anchor.</summary>
	private static System.Func<EntityId, Vector3?> Anchor(Callable callable) => container =>
	{
		var value = callable.Call(container.ToGodot());
		return value.VariantType switch
		{
			Variant.Type.Vector3 => value.AsVector3(),
			Variant.Type.Vector2 => new Vector3(value.AsVector2().X, value.AsVector2().Y, 0f),
			_ => null,
		};
	};

	/// <summary>Emits the registry's buffered events as signals, in order, then clears them.</summary>
	private string Flush(ContainmentResult result)
	{
		var events = _registry.Events;
		for (var i = 0; i < events.Count; i++)
		{
			var e = events[i];
			var position = e.Position.HasValue ? Variant.From(e.Position.Value) : default;
			switch (e.Kind)
			{
				case ContainmentEventKind.Entered:
					EmitSignal(SignalName.occupant_entered, e.Container.ToGodot(), e.Occupant.ToGodot());
					break;
				case ContainmentEventKind.Exited:
					EmitSignal(SignalName.occupant_left, e.Container.ToGodot(), e.Occupant.ToGodot(), "exited", position);
					break;
				case ContainmentEventKind.Ejected:
					EmitSignal(SignalName.occupant_left, e.Container.ToGodot(), e.Occupant.ToGodot(), "ejected", position);
					break;
				case ContainmentEventKind.OccupantDestroyed:
					EmitSignal(SignalName.occupant_left, e.Container.ToGodot(), e.Occupant.ToGodot(), "destroyed", position);
					break;
				case ContainmentEventKind.OccupantLost:
					EmitSignal(SignalName.occupant_left, e.Container.ToGodot(), e.Occupant.ToGodot(), "lost", position);
					break;
				case ContainmentEventKind.ContainerDestroyed:
					EmitSignal(SignalName.container_destroyed, e.Container.ToGodot());
					break;
			}
		}
		_registry.ClearEvents();
		return Reason(result);
	}

	/// <summary>"" for <see cref="ContainmentResult.Ok"/>, otherwise the result name in snake_case.</summary>
	private static string Reason(ContainmentResult result)
	{
		if (result == ContainmentResult.Ok)
		{
			return "";
		}
		var name = result.ToString();
		var text = new StringBuilder(name.Length + 4);
		for (var i = 0; i < name.Length; i++)
		{
			if (char.IsUpper(name[i]) && i > 0)
			{
				text.Append('_');
			}
			text.Append(char.ToLowerInvariant(name[i]));
		}
		return text.ToString();
	}
}
