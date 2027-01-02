class_name UnitMover
extends RefCounted
## The movement state of one unit (C-09, M3-02), on the simulation plane of its spatial adapter (C-03):
## (x, y) for a Node2D, (x, z) for a Node3D. UnitEntity and UnitEntity2D own one each, so 2D and 3D run
## the same code. A MovementSystem advances every registered mover once per physics tick, in batches.
## While registered, the numbers that change every tick (cursor, velocity, facing, max_speed, timers) live
## in the system's MoverBatchWorkspace (C#, #568) and the properties here read them from it, so a tick
## costs no GDScript per unit. This class owns the order and the signals, and sends every change.
##
## Order lifecycle: request() queues an order (PENDING); the system asks the navigation backend
## (C-07) for a path (MOVING), or fails the order (`failed`, reason). A moving unit follows the path
## with a cursor and finishes (`finished`, once) when it is within arrival_tolerance of the last point,
## or when it is stuck inside arrival_radius of it (a crowd around the goal); it then stands still.
## stop() also stands the unit still; stop() and a new request() end the current order without a
## signal.
##
## Timers, per physics tick (MovementProfile, "Entity timers"): see MoverBatchWorkspace for the exact
## stuck prevention, facing smoothing and passive movement rules and their deterministic order.
##
## Effective speed (#342): `max_speed` is the speed limit of the current tick. It is profile.max_speed
## unless the MovementSystem has an attribute set bound (MovementSystem.bind_attributes()); then it is the
## profile value through the unit's modifiers, read once per tick. A slow lowers it, a root sets it to 0
## (the unit stands still and keeps its order: it is never stuck, and it resumes when the root goes), a
## buff raises it.

signal finished
signal failed(reason: StringName)
signal passive_started
signal passive_finished

enum State { IDLE, PENDING, MOVING }

const REASON_UNREACHABLE := &"unreachable"
const REASON_NO_NAVIGATION := &"no_navigation"
const REASON_NO_MOVEMENT_SYSTEM := &"no_movement_system"
const REASON_INVALID_TARGET := &"invalid_target"
const REASON_INVALID_PROFILE := &"invalid_profile"

## The C-03 adapter of the host (SpatialAdapter2D or SpatialAdapter3D).
var spatial: RefCounted
var profile: MovementProfile:
	set(value):
		profile = value
		_regroup()
## Optional. Its `domain` (M11-01) selects the movement domain whose backend answers this unit's path
## queries and walkability clamp; the MovementSystem also refuses a query the profile does not suit
## (DomainNavigation.validate_query, e.g. another dimension) with `no_navigation`. Null: the ground domain.
var navigation_profile: NavigationProfile:
	set(value):
		navigation_profile = value
		_regroup()
var state := State.IDLE
## The requested goal in the adapter's dimension (Vector2 in 2D, Vector3 in 3D).
var target: Variant
## The current path on the simulation plane and the index of the point being steered to.
var path := PackedVector2Array()
var cursor: int:
	get:
		return _workspace.get_cursor(_slot) if _workspace != null else _cursor
var velocity: Vector2:
	get:
		return _workspace.get_velocity(_slot) if _workspace != null else _velocity
	set(value):
		_velocity = value
		if _workspace != null:
			_workspace.set_velocity(_slot, value)
var facing: Vector2:
	get:
		return _workspace.get_facing(_slot) if _workspace != null else _facing
	set(value):
		_facing = value
		if _workspace != null:
			_workspace.set_facing(_slot, value)
## The effective max speed of the last tick.
var max_speed: float:
	get:
		return _workspace.get_max_speed(_slot) if _workspace != null else _max_speed
## Signals raised during a tick, emitted by flush_events() once the whole batch is applied.
var _events: Array = []
## The values of the properties above while the mover is not registered.
var _cursor := -1
var _velocity := Vector2.ZERO
var _facing := Vector2.ZERO
var _max_speed := 0.0
## The MovementSystem that steps this mover, its workspace, the mover's slot there, and its registration
## number (the order of steps and signals; the last one after it unregisters). Null and -1 otherwise.
var _system: Node
var _workspace: RefCounted
var _slot := -1
var _sequence := -1


func _init(adapter: RefCounted, movement_profile: MovementProfile = null, nav_profile: NavigationProfile = null) -> void:
	spatial = adapter
	profile = movement_profile if movement_profile != null else MovementProfile.shared_default()
	navigation_profile = nav_profile
	facing = adapter.get_forward()
	_max_speed = profile.max_speed


func get_dimension() -> int:
	return spatial.get_dimension()


## The host's EntityId (its `entity_id`), or EntityId.INVALID when it has none: the key of its attributes.
func get_entity_id() -> int:
	var id: Variant = spatial.get_host().get(&"entity_id")
	return id if id is int else EntityId.INVALID


## The movement domain (M11-01) the unit moves in: its navigation profile's, or ground without one.
func get_domain() -> StringName:
	return navigation_profile.domain if navigation_profile != null else MovementDomain.GROUND


## Queues a move to `goal` (Vector2 in 2D, Vector3 in 3D); replaces the current order.
func request(goal: Variant) -> void:
	var expected := TYPE_VECTOR2 if get_dimension() == SpatialDimension.DIM_2D else TYPE_VECTOR3
	if typeof(goal) != expected:
		_end_order()
		_queue_event([&"failed", REASON_INVALID_TARGET])
		return
	_end_order()
	target = goal
	_set_order(State.PENDING, PackedVector2Array(), -1)


## Ends the current order without a signal and stops the unit where it is.
func stop() -> void:
	_end_order()
	velocity = Vector2.ZERO


func is_moving() -> bool:
	return state != State.IDLE


## The query start in the backend's dimension: the host's global position.
func get_query_origin() -> Variant:
	return spatial.get_host().global_position


## Called by the system with the path for the pending order (in the adapter's dimension).
func accept_path(result: Variant) -> void:
	if state != State.PENDING:
		return
	var plane := PackedVector2Array()
	if result is PackedVector3Array:
		for point: Vector3 in result:
			plane.append(Vector2(point.x, point.z))
	elif result is PackedVector2Array:
		plane = result
	if plane.is_empty():
		fail(REASON_UNREACHABLE)
		return
	_set_order(State.MOVING, plane, 0)


## Ends the current order with `failed(reason)` (emitted at the next flush).
func fail(reason: StringName) -> void:
	_end_order()
	_queue_event([&"failed", reason])


## Emits the signals queued since the last flush, in order.
func flush_events() -> void:
	var events := _events
	_events = []
	for event: Array in events:
		match event[0]:
			&"finished":
				finished.emit()
			&"failed":
				failed.emit(event[1])
			&"passive_started":
				passive_started.emit()
			&"passive_finished":
				passive_finished.emit()


func has_events() -> bool:
	return not _events.is_empty()


func _end_order() -> void:
	target = null
	_set_order(State.IDLE, PackedVector2Array(), -1)


## The order state lives on both sides: GDScript reads it, the workspace steps it.
func _set_order(new_state: UnitMover.State, new_path: PackedVector2Array, new_cursor: int) -> void:
	state = new_state
	path = new_path
	_cursor = new_cursor
	if _workspace != null:
		_workspace.set_order(_slot, state, path, new_cursor)


## Called by the system when the workspace finished the order: it has already reset its own side.
func _finish_order() -> void:
	target = null
	state = State.IDLE
	path = PackedVector2Array()
	_cursor = -1
	_queue_event([&"finished"])


func _queue_event(event: Array) -> void:
	if _events.is_empty() and is_instance_valid(_system):
		_system._queue_flush(self)
	_events.append(event)


func _regroup() -> void:
	if is_instance_valid(_system):
		_system._groups_dirty = true


## Called by MovementSystem.register(): hands the state to slot `slot` of `workspace`.
func _attach(system: Node, workspace: RefCounted, slot: int, sequence: int) -> void:
	_system = system
	_workspace = workspace
	_slot = slot
	_sequence = sequence
	workspace.set_order(slot, state, path, _cursor)
	workspace.set_velocity(slot, _velocity)
	workspace.set_facing(slot, _facing)
	workspace.set_max_speed(slot, _max_speed)


## Called by MovementSystem.unregister(): takes the state back.
func _detach() -> void:
	_cursor = cursor
	_velocity = velocity
	_facing = facing
	_max_speed = max_speed
	_system = null
	_workspace = null
	_slot = -1
