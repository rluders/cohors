class_name UnitMover
extends RefCounted
## The movement state of one unit (C-09, M3-02), on the simulation plane of its spatial adapter (C-03):
## (x, y) for a Node2D, (x, z) for a Node3D. UnitEntity and UnitEntity2D own one each, so 2D and 3D run
## the same code. A MovementSystem advances every registered mover once per physics tick, in batches:
## it answers the path queries, calls the C# stages, integrates, and then hands the result back here.
## Nothing else moves the unit.
##
## Order lifecycle: request() queues an order (PENDING); the system asks the navigation backend
## (C-07) for a path (MOVING), or fails the order (`failed`, reason). A moving unit follows the path
## with a cursor and finishes (`finished`, once) when it is within arrival_tolerance of the last point,
## or when it is stuck inside arrival_radius of it (a crowd around the goal); it then stands still.
## stop() also stands the unit still; stop() and a new request() end the current order without a
## signal.
##
## Timers, per physics tick (MovementProfile, "Entity timers"):
## - Stuck prevention: while moving, the speeds of the last stuck_window_ticks ticks are summed, and so
##   are the speeds the target stage asked for (max_speed while seeking, max_speed * distance /
##   arrival_radius while arriving). When the first sum is below stuck_speed_fraction of the second the
##   unit side-steps for stuck_side_ticks ticks: perpendicular to the direction of the current
##   waypoint, on the side farther from the previous path point (the (y, -x) side at the first point).
##   A stuck unit that is already nearer the next path point than its current waypoint is skips that
##   waypoint instead (it lies inside an obstacle the path does not know about). A stuck unit inside
##   arrival_radius of the goal finishes instead (other units crowd the goal). A stuck unit with
##   neighbours inside its separation radius (neighbor_count > 0) does not side-step: a crowd slows it,
##   not the geometry, the neighbours move on, and a forced side-step across a compressed crowd locks
##   it up against walls (the choke point of the 1,000-unit crowd, M3-09). The side-step is for a
##   lone unit in a corner.
## - Facing smoothing: the facing is the mean of the last facing_smoothing_ticks movement directions
##   faster than rest_speed; the window resets when something else moves the unit.
## - Passive movement: `passive_started` when the unit moves faster than rest_speed without an order
##   (pushed by separation), `passive_finished` when it slows below rest_speed or gets an order.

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

const _NONE := 0
const _SEEK := 1
const _ARRIVE := 2

## The C-03 adapter of the host (SpatialAdapter2D or SpatialAdapter3D).
var spatial: RefCounted
var profile: MovementProfile
var state := State.IDLE
## The requested goal in the adapter's dimension (Vector2 in 2D, Vector3 in 3D).
var target: Variant
## The current path on the simulation plane and the index of the point being steered to.
var path := PackedVector2Array()
var cursor := -1
var velocity := Vector2.ZERO
var facing := Vector2.ZERO
## Units inside the separation radius at the last step, set by the MovementSystem before end_tick().
var neighbor_count := 0

var _speeds: Array[float] = []
var _speed_sum := 0.0
var _expected: Array[float] = []
var _expected_sum := 0.0
## The speed the target stage asks for this tick (set by steering_target()).
var _expected_speed := 0.0
var _side_ticks_left := 0
var _directions: Array[Vector2] = []
var _direction_sum := Vector2.ZERO
var _last_position := Vector2.INF
var _passive := false
## Signals raised during a tick, emitted by flush_events() once the whole batch is applied.
var _events: Array = []


func _init(adapter: RefCounted, movement_profile: MovementProfile = null) -> void:
	spatial = adapter
	profile = movement_profile if movement_profile != null else MovementProfile.shared_default()
	facing = adapter.get_forward()


func get_dimension() -> int:
	return spatial.get_dimension()


## Queues a move to `goal` (Vector2 in 2D, Vector3 in 3D); replaces the current order.
func request(goal: Variant) -> void:
	var expected := TYPE_VECTOR2 if get_dimension() == SpatialDimension.DIM_2D else TYPE_VECTOR3
	if typeof(goal) != expected:
		_end_order()
		_events.append([&"failed", REASON_INVALID_TARGET])
		return
	_end_order()
	target = goal
	state = State.PENDING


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
	path = plane
	cursor = 0
	state = State.MOVING
	_reset_stuck()


## Ends the current order with `failed(reason)` (emitted at the next flush).
func fail(reason: StringName) -> void:
	_end_order()
	_events.append([&"failed", reason])


## Start of a tick: the sim position, after resetting the facing filter if something else moved the
## host since the last tick.
func begin_tick() -> Vector2:
	var position: Vector2 = spatial.get_sim_position()
	if _last_position != Vector2.INF and not position.is_equal_approx(_last_position):
		_directions.clear()
		_direction_sum = Vector2.ZERO
	return position


## The steering target and mode for this tick (PathCursor semantics: skip intermediate points within
## waypoint_tolerance, never past the last; seek before the last point, arrive on it).
func steering_target(position: Vector2) -> Array:
	_expected_speed = 0.0
	if state != State.MOVING or path.is_empty():
		return [position, _NONE]
	var tolerance := maxf(profile.waypoint_tolerance, 0.000001)
	while cursor < path.size() - 1 and path[cursor].distance_squared_to(position) <= tolerance * tolerance:
		cursor += 1
	if cursor < path.size() - 1:
		_expected_speed = profile.max_speed
		return [path[cursor], _SEEK]
	var distance := path[cursor].distance_to(position)
	if distance > profile.arrival_tolerance:
		_expected_speed = profile.max_speed * (clampf(distance / profile.arrival_radius, 0.0, 1.0) if profile.arrival_radius > 0.0 else 1.0)
	return [path[cursor], _ARRIVE]


## The stage output, or the side-step while stuck prevention is forcing one.
func adjust_desired(desired: Vector2, position: Vector2) -> Vector2:
	if state != State.MOVING or _side_ticks_left <= 0:
		return desired
	_side_ticks_left -= 1
	var direction := (path[cursor] - position).normalized()
	if direction == Vector2.ZERO:
		return desired
	var side_a := Vector2(direction.y, -direction.x)
	var side_b := -side_a
	if cursor == 0:
		return side_a * profile.max_speed
	var previous := path[cursor - 1]
	if (position + side_a).distance_to(previous) > (position + side_b).distance_to(previous):
		return side_a * profile.max_speed
	return side_b * profile.max_speed


## End of a tick: applies the integrated state through the adapter, then updates the timers and the
## order. Signals are queued for flush_events(). A unit that stands still is not written to.
func end_tick(position: Vector2, new_velocity: Vector2) -> void:
	var moved := new_velocity != Vector2.ZERO or velocity != Vector2.ZERO or position != _last_position
	velocity = new_velocity
	var speed := velocity.length()
	var smoothed := _smoothed_facing(speed)
	if smoothed != Vector2.ZERO:
		facing = smoothed
	if moved:
		spatial.apply_transform(position, smoothed)
	_last_position = position
	if state == State.MOVING:
		_update_order(position, speed)
	_update_passive(velocity.length())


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


func _update_order(position: Vector2, speed: float) -> void:
	var goal := path[path.size() - 1]
	var distance := position.distance_to(goal)
	var on_last := cursor == path.size() - 1
	if on_last and distance <= profile.arrival_tolerance:
		_complete()
		return
	if _update_stuck(speed):
		if on_last and distance <= maxf(profile.arrival_radius, profile.arrival_tolerance):
			# Something (usually other units around the goal) keeps it from getting closer.
			_complete()
		elif not on_last and position.distance_to(path[cursor + 1]) < path[cursor].distance_to(path[cursor + 1]):
			# Already past a waypoint it cannot reach (inside an obstacle the path does not know).
			cursor += 1
		elif neighbor_count == 0:
			_side_ticks_left = profile.stuck_side_ticks


## True when the window has just shown the unit stuck; the window then starts over.
func _update_stuck(speed: float) -> bool:
	var window := profile.stuck_window_ticks
	if window <= 0:
		return false
	_speeds.append(speed)
	_speed_sum += speed
	_expected.append(_expected_speed)
	_expected_sum += _expected_speed
	if _speeds.size() > window:
		_speed_sum -= _speeds.pop_front()
		_expected_sum -= _expected.pop_front()
	if _speeds.size() < window or _expected_sum <= 0.000001 or _speed_sum >= _expected_sum * profile.stuck_speed_fraction:
		return false
	_reset_stuck()
	return true


func _smoothed_facing(speed: float) -> Vector2:
	if speed < profile.rest_speed or speed <= 0.0:
		return Vector2.ZERO
	var direction := velocity / speed
	var window := profile.facing_smoothing_ticks
	if window <= 1:
		return direction
	_directions.append(direction)
	_direction_sum += direction
	if _directions.size() > window:
		_direction_sum -= _directions.pop_front()
	if _directions.size() < window:
		return direction
	var mean := _direction_sum / float(window)
	return mean.normalized() if mean.length() > 0.000001 else direction


func _update_passive(speed: float) -> void:
	var passive := state == State.IDLE and speed > maxf(profile.rest_speed, 0.000001)
	if passive == _passive:
		return
	_passive = passive
	_events.append([&"passive_started" if passive else &"passive_finished"])


func _complete() -> void:
	_end_order()
	velocity = Vector2.ZERO
	_events.append([&"finished"])


func _end_order() -> void:
	state = State.IDLE
	target = null
	path = PackedVector2Array()
	cursor = -1
	_reset_stuck()


func _reset_stuck() -> void:
	_speeds.clear()
	_speed_sum = 0.0
	_expected.clear()
	_expected_sum = 0.0
	_side_ticks_left = 0
