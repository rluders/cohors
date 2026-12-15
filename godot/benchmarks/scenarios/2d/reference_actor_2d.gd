class_name ReferenceActor2D
extends CharacterBody2D
## Benchmark-only 2D reference actor (M0.5-01). NOT a framework feature and not part of the addon's
## API: production 2D movement belongs to M3.
##
## It mirrors the movement math of the legacy UnitEntity + demo Soldier on NavigationAgent2D, so the
## synthetic 2D workload costs what the 3D one would in 2D: per-unit agent with avoidance, velocity
## toward the next path point scaled by speed * delta, stuck prevention, rotation low-pass filter,
## passive-movement tracking, and Soldier's velocity + move_and_slide. Distances are the 3D values
## times ReferenceWorkload.PIXELS_PER_METER. Keep it in step with UnitEntity until M3 replaces both.

signal movement_finished
signal passive_movement_started
signal passive_movement_finished

const PPM := ReferenceWorkload.PIXELS_PER_METER

# UnitEntity defaults.
var INITIAL_DISPERSION_FACTOR := 0.1 * PPM
var PASSIVE_MOVEMENT_TRACKING_ENABLED := true
var STUCK_PREVENTION_ENABLED := true
var STUCK_PREVENTION_WINDOW_SIZE := 10
var STUCK_PREVENTION_THRESHOLD := 0.3
var STUCK_PREVENTION_SIDE_MOVES := 15
var ROTATION_LOW_PASS_FILTER_ENABLED := true
var ROTATION_LOW_PASS_FILTER_WINDOW_SIZE := 10
var ROTATION_LOW_PASS_FILTER_VELOCITY_THRESHOLD := 0.01 * PPM

## Soldier speed (100) in pixels.
var speed := 100.0 * PPM

var _interim_speed := 0.0
var _stuck_prevention_window: Array[float] = []
var _total_velocity_in_stuck_prevention_window := 0.0
var _number_of_forced_side_moves_left := 0
var _rotation_low_pass_filter_window: Array[Vector2] = []
var _total_direction_in_the_low_pass_filter_window := Vector2.ZERO
var _previously_set_global_transform_of_unit = null
var _passive_movement_detected := false

@onready var navigation_agent: NavigationAgent2D = $NavigationAgent2D


func _ready() -> void:
	add_to_group("benchmark_actors")
	navigation_agent.velocity_computed.connect(_on_velocity_computed)
	navigation_agent.navigation_finished.connect(_on_navigation_finished)
	_align_unit_position_to_navigation()
	move(global_position + Vector2(randf(), randf()).normalized() * INITIAL_DISPERSION_FACTOR)


func _physics_process(delta: float) -> void:
	_interim_speed = speed * delta
	var fake_direction := _get_fake_direction_due_to_stuck_prevention()
	if fake_direction != Vector2.ZERO:
		navigation_agent.set_velocity(fake_direction * _interim_speed)
		return
	var next_path_position := navigation_agent.get_next_path_position()
	navigation_agent.set_velocity((next_path_position - global_position).normalized() * _interim_speed)


## The Move state's entry: snap the target to the navigation map, then move.
func command_move(target: Vector2) -> void:
	move(NavigationServer2D.map_get_closest_point(navigation_agent.get_navigation_map(), target))


func move(movement_target: Vector2) -> void:
	navigation_agent.target_position = movement_target


func stop() -> void:
	navigation_agent.target_position = Vector2.INF


func _align_unit_position_to_navigation() -> void:
	await get_tree().process_frame
	global_position = NavigationServer2D.map_get_closest_point(navigation_agent.get_navigation_map(), global_position)


func _is_moving_actively() -> bool:
	return navigation_agent.get_next_path_position() != global_position


func _get_fake_direction_due_to_stuck_prevention() -> Vector2:
	if not STUCK_PREVENTION_ENABLED or not _is_moving_actively() or _number_of_forced_side_moves_left == 0:
		return Vector2.ZERO
	_number_of_forced_side_moves_left -= 1
	var direction_to_target := (navigation_agent.get_next_path_position() - global_position).normalized()
	var path := navigation_agent.get_current_navigation_path()
	var path_index := navigation_agent.get_current_navigation_path_index()
	# 3D rotates about +Y by ±90°; on the (x, z) plane that is ∓90° here.
	if path.size() <= 1 or path_index == 0:
		return direction_to_target.rotated(-PI / 2.0)
	var option_a := direction_to_target.rotated(-PI / 2.0)
	var option_b := direction_to_target.rotated(PI / 2.0)
	var previous_path_position := path[path_index - 1]
	if (global_position + option_a).distance_to(previous_path_position) > (global_position + option_b).distance_to(previous_path_position):
		return option_a
	return option_b


func _update_stuck_prevention(safe_velocity: Vector2) -> void:
	if not _is_moving_actively():
		return
	_stuck_prevention_window.append(safe_velocity.length())
	_total_velocity_in_stuck_prevention_window += safe_velocity.length()
	if _stuck_prevention_window.size() > STUCK_PREVENTION_WINDOW_SIZE:
		_total_velocity_in_stuck_prevention_window -= _stuck_prevention_window.pop_front()
	var threshold := _interim_speed * STUCK_PREVENTION_WINDOW_SIZE * STUCK_PREVENTION_THRESHOLD
	if _stuck_prevention_window.size() == STUCK_PREVENTION_WINDOW_SIZE and _total_velocity_in_stuck_prevention_window < threshold:
		_number_of_forced_side_moves_left = STUCK_PREVENTION_SIDE_MOVES


func _get_filtered_rotation_direction(safe_velocity: Vector2) -> Vector2:
	var direction := safe_velocity.normalized()
	if _previously_set_global_transform_of_unit != null and not _previously_set_global_transform_of_unit.is_equal_approx(global_transform):
		_rotation_low_pass_filter_window = []
		_total_direction_in_the_low_pass_filter_window = Vector2.ZERO
	if safe_velocity.length() >= ROTATION_LOW_PASS_FILTER_VELOCITY_THRESHOLD:
		_rotation_low_pass_filter_window.append(direction)
		_total_direction_in_the_low_pass_filter_window += direction
	if _rotation_low_pass_filter_window.size() > ROTATION_LOW_PASS_FILTER_WINDOW_SIZE:
		_total_direction_in_the_low_pass_filter_window -= _rotation_low_pass_filter_window.pop_front()
	if _rotation_low_pass_filter_window.size() == ROTATION_LOW_PASS_FILTER_WINDOW_SIZE:
		return _total_direction_in_the_low_pass_filter_window / float(ROTATION_LOW_PASS_FILTER_WINDOW_SIZE)
	return direction


func _rotate_in_direction(direction: Vector2) -> void:
	if ROTATION_LOW_PASS_FILTER_ENABLED:
		direction = _get_filtered_rotation_direction(direction)
	if not is_zero_approx(direction.length()):
		global_rotation = direction.angle()


func _update_passive_movement_tracking(safe_velocity: Vector2) -> void:
	if not PASSIVE_MOVEMENT_TRACKING_ENABLED:
		return
	if _is_moving_actively() or safe_velocity.is_zero_approx():
		if _passive_movement_detected:
			_passive_movement_detected = false
			passive_movement_finished.emit()
		return
	if not _passive_movement_detected:
		_passive_movement_detected = true
		passive_movement_started.emit()


func _on_velocity_computed(safe_velocity: Vector2) -> void:
	_update_stuck_prevention(safe_velocity)
	_rotate_in_direction(safe_velocity)
	# Soldier: velocity + move_and_slide instead of UnitEntity's move_toward.
	velocity = safe_velocity
	move_and_slide()
	_previously_set_global_transform_of_unit = global_transform
	_update_passive_movement_tracking(safe_velocity)


func _on_navigation_finished() -> void:
	navigation_agent.target_position = Vector2.INF
	movement_finished.emit()
