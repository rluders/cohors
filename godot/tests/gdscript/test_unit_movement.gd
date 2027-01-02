extends GdUnitTestSuite
## M3-02, M3-08: UnitEntity and UnitEntity2D move through the MovementSystem (navigation path, C# steering
## stages, one integration step) without a NavigationAgent. The world is a 20 x 12 grid (cell 1.0)
## served by the grid backend, stepped by hand at 60 Hz.

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"
const GRID := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"
const WIDTH := 20
const HEIGHT := 12
const DELTA := 1.0 / 60.0

var _world: Node
var _system: MovementSystem
var _blocked: Array[Vector2i] = []
var _profile: MovementProfile


func before_test() -> void:
	_blocked.clear()
	_profile = MovementProfile.new()
	_profile.max_speed = 4.0
	_profile.max_acceleration = 20.0
	_profile.arrival_radius = 1.0
	_profile.arrival_tolerance = 0.05
	_profile.waypoint_tolerance = 0.3
	_profile.agent_radius = 0.3
	_profile.separation_radius = 1.0


func after_test() -> void:
	if _world != null and is_instance_valid(_world):
		_world.free()
	_world = null


## A world with a grid backend in `dimension` and a manually stepped MovementSystem.
func _make_world(dimension: int, blocked: Array[Vector2i] = []) -> void:
	_blocked = blocked
	_world = Node.new()
	add_child(_world)
	var cost := PackedInt32Array()
	cost.resize(WIDTH * HEIGHT)
	cost.fill(100)
	var cells := PackedByteArray()
	cells.resize(WIDTH * HEIGHT)
	for cell in blocked:
		cells[cell.y * WIDTH + cell.x] = 1
	var elevation := PackedFloat32Array()
	elevation.resize(WIDTH * HEIGHT)
	var grid: Resource = load(GRID).new()
	grid.set_cells(WIDTH, HEIGHT, 1.0, 8, Vector2.ZERO, cost, elevation, cells)
	var runtime: Node = load(RUNTIME).new()
	runtime.set("Grid", grid)
	_world.add_child(runtime)
	var backend: Node = load(GRID_RESOURCE).new()
	backend.set("Runtime", runtime)
	_world.add_child(backend)
	var nav_profile := NavigationProfile.new()
	nav_profile.dimension = dimension
	assert_bool(backend.prepare(nav_profile, RID())).is_true()
	_system = MovementSystem.new()
	_system.auto_step = false
	_system.navigation_backend = backend
	_world.add_child(_system)


func _unit(dimension: int, at: Vector2) -> Node:
	var unit: Node
	if dimension == SpatialDimension.DIM_2D:
		unit = UnitEntity2D.new()
		unit.position = at
	else:
		unit = UnitEntity.new()
		unit.position = Vector3(at.x, 0.25, at.y)
	unit.movement_profile = _profile
	_world.add_child(unit)
	return unit


func _goal(dimension: int, point: Vector2) -> Variant:
	return point if dimension == SpatialDimension.DIM_2D else Vector3(point.x, 0.0, point.y)


func _sim(unit: Node) -> Vector2:
	return unit.spatial.get_sim_position()


## Steps until `done` is true or `ticks` run out; returns the ticks used (-1 when it never happened).
func _step_until(done: Callable, ticks: int) -> int:
	for tick in ticks:
		_system.step(DELTA)
		if done.call():
			return tick + 1
	return -1


func _counter(unit: Node) -> Dictionary:
	var counts := {"finished": 0, "failed": [], "passive_started": 0, "passive_finished": 0}
	unit.movement_finished.connect(func() -> void: counts.finished += 1)
	unit.movement_failed.connect(func(reason: StringName) -> void: counts.failed.append(reason))
	unit.passive_movement_started.connect(func() -> void: counts.passive_started += 1)
	unit.passive_movement_finished.connect(func() -> void: counts.passive_finished += 1)
	return counts


func test_unit_reaches_a_target_and_stops_within_tolerance() -> void:
	for dimension: int in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		_make_world(dimension)
		var unit := _unit(dimension, Vector2(2.5, 2.5))
		var counts := _counter(unit)
		var goal := Vector2(15.5, 8.5)
		unit.move(_goal(dimension, goal))
		assert_bool(unit.is_moving()).is_true()
		var ticks := _step_until(func() -> bool: return counts.finished > 0, 600)
		assert_int(ticks).override_failure_message("%dD unit never arrived" % dimension).is_greater(0)
		assert_float(_sim(unit).distance_to(goal)).is_less_equal(_profile.arrival_tolerance)
		assert_bool(unit.is_moving()).is_false()
		# It stays put afterwards.
		var at := _sim(unit)
		_step_until(func() -> bool: return false, 60)
		assert_vector(_sim(unit)).is_equal_approx(at, Vector2(0.0001, 0.0001))
		assert_int(counts.finished).is_equal(1)
		assert_array(counts.failed).is_empty()
		if dimension == SpatialDimension.DIM_3D:
			assert_float(unit.global_position.y).is_equal_approx(0.25, 0.0001)
		after_test()


func test_movement_finished_fires_exactly_once_per_completed_order() -> void:
	_make_world(SpatialDimension.DIM_2D)
	var unit := _unit(SpatialDimension.DIM_2D, Vector2(2.5, 2.5))
	var counts := _counter(unit)
	unit.move(Vector2(6.5, 2.5))
	assert_int(_step_until(func() -> bool: return counts.finished > 0, 600)).is_greater(0)
	_step_until(func() -> bool: return false, 30)
	assert_int(counts.finished).is_equal(1)
	# A replaced order does not finish; only the one that completes does.
	unit.move(Vector2(10.5, 6.5))
	_step_until(func() -> bool: return false, 10)
	unit.move(Vector2(2.5, 6.5))
	assert_int(_step_until(func() -> bool: return counts.finished > 1, 600)).is_greater(0)
	_step_until(func() -> bool: return false, 30)
	assert_int(counts.finished).is_equal(2)
	assert_float(_sim(unit).distance_to(Vector2(2.5, 6.5))).is_less_equal(_profile.arrival_tolerance)
	# stop() ends an order silently and stands the unit still.
	unit.move(Vector2(15.5, 6.5))
	_step_until(func() -> bool: return false, 20)
	unit.stop()
	var at := _sim(unit)
	_step_until(func() -> bool: return false, 30)
	assert_vector(_sim(unit)).is_equal_approx(at, Vector2(0.0001, 0.0001))
	assert_int(counts.finished).is_equal(2)


func test_unreachable_target_fails_the_order_without_moving() -> void:
	# A closed box of walls around (15, 5).
	var walls: Array[Vector2i] = []
	for x in range(13, 18):
		for y in range(3, 8):
			if x == 13 or x == 17 or y == 3 or y == 7:
				walls.append(Vector2i(x, y))
	for dimension: int in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		_make_world(dimension, walls)
		var unit := _unit(dimension, Vector2(2.5, 2.5))
		var counts := _counter(unit)
		var start := _sim(unit)
		unit.move(_goal(dimension, Vector2(15.5, 5.5)))
		_step_until(func() -> bool: return false, 120)
		assert_array(counts.failed).contains_exactly([UnitMover.REASON_UNREACHABLE])
		assert_int(counts.finished).is_equal(0)
		assert_bool(unit.is_moving()).is_false()
		assert_vector(_sim(unit)).is_equal_approx(start, Vector2(0.0001, 0.0001))
		after_test()


func test_wrong_target_type_and_missing_system_fail_clearly() -> void:
	_make_world(SpatialDimension.DIM_3D)
	var unit := _unit(SpatialDimension.DIM_3D, Vector2(2.5, 2.5))
	var counts := _counter(unit)
	unit.mover.request(Vector2(4, 4))
	_system.step(DELTA)
	assert_array(counts.failed).contains_exactly([UnitMover.REASON_INVALID_TARGET])
	after_test()
	# No MovementSystem in the world: a deferred failure, never a silent no-op.
	_world = Node.new()
	add_child(_world)
	var lonely := UnitEntity2D.new()
	_world.add_child(lonely)
	var lonely_counts := _counter(lonely)
	lonely.move(Vector2(5, 5))
	await get_tree().process_frame
	assert_array(lonely_counts.failed).contains_exactly([UnitMover.REASON_NO_MOVEMENT_SYSTEM])


func test_unit_does_not_cross_a_blocked_wall() -> void:
	# A wall at x = 10 from y = 0 to y = 8; the only way round is below it.
	var walls: Array[Vector2i] = []
	for y in range(0, 9):
		walls.append(Vector2i(10, y))
	for dimension: int in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		_make_world(dimension, walls)
		var unit := _unit(dimension, Vector2(7.5, 3.5))
		var counts := _counter(unit)
		var goal := Vector2(13.5, 3.5)
		unit.move(_goal(dimension, goal))
		var crossed := []
		var below_wall := false
		for tick in 900:
			_system.step(DELTA)
			var position := _sim(unit)
			if Vector2i(position.floor()) in walls:
				crossed.append(position)
			if position.y > 9.0:
				below_wall = true
			if counts.finished > 0:
				break
		assert_array(crossed).override_failure_message("%dD unit entered the wall at %s" % [dimension, crossed]).is_empty()
		assert_bool(below_wall).is_true()
		assert_int(counts.finished).is_equal(1)
		assert_float(_sim(unit).distance_to(goal)).is_less_equal(_profile.arrival_tolerance)
		after_test()


func test_stuck_prevention_frees_a_pinned_unit() -> void:
	# The obstacle overlaps the unit and lies straight on its path: the push-out cancels the seek, so
	# the unit stops dead. Stuck prevention side-steps it, and avoidance then takes it round.
	for enabled: bool in [true, false]:
		_make_world(SpatialDimension.DIM_2D)
		_profile.stuck_window_ticks = 10 if enabled else 0
		_system.obstacles = PackedFloat32Array([6.5, 5.5, 0.8])
		var unit := _unit(SpatialDimension.DIM_2D, Vector2(5.5, 5.5))
		var counts := _counter(unit)
		unit.move(Vector2(12.5, 5.5))
		var ticks := _step_until(func() -> bool: return counts.finished > 0, 900)
		if enabled:
			assert_int(ticks).override_failure_message("stuck prevention did not free the unit").is_greater(0)
			assert_float(_sim(unit).distance_to(Vector2(12.5, 5.5))).is_less_equal(_profile.arrival_tolerance)
		else:
			# Without it the unit never gets past: the timer is what frees it.
			assert_int(ticks).is_equal(-1)
			assert_float(_sim(unit).x).is_less(6.5)
		after_test()


func test_a_stuck_unit_in_a_crowd_does_not_side_step() -> void:
	# A slow unit with neighbours inside its separation radius is held by the crowd, not by a corner:
	# a forced side-step across a compressed crowd locked 58 of 1,000 units against the wall of the
	# choke point (M3-09). A lone stuck unit still side-steps (test_stuck_prevention_frees_a_pinned_unit).
	var side_steps := {}
	for neighbors: int in [0, 3]:
		_make_world(SpatialDimension.DIM_2D)
		var unit := _unit(SpatialDimension.DIM_2D, Vector2(5.5, 5.5))
		# On the unit's line of travel, so their separation never pushes it sideways.
		for index in neighbors:
			_unit(SpatialDimension.DIM_2D, Vector2(5.5 - 0.3 * (index + 1), 5.5))
		unit.move(Vector2(12.5, 5.5))
		# Steps of no time pin it: a full window of ticks at no speed while the path asks for max speed.
		for tick in _profile.stuck_window_ticks + 2:
			_system.step(0.0)
		assert_int(unit.mover.state).is_equal(UnitMover.State.MOVING)
		assert_vector(_sim(unit)).is_equal(Vector2(5.5, 5.5))
		_system.step(DELTA)
		side_steps[neighbors] = absf(unit.mover.velocity.y) > 0.001
		after_test()
	assert_bool(side_steps[0]).override_failure_message("a lone stuck unit must side-step").is_true()
	assert_bool(side_steps[3]).override_failure_message("a stuck unit in a crowd must not side-step").is_false()


func test_a_small_group_moves_when_stepped_after_a_larger_one() -> void:
	# #568: the groups share the workspace's stage buffers, which keep the largest group's size. A whole
	# buffer handed to the backend made every smaller group's batch the wrong size, and its units never moved.
	for dimension: int in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		_make_world(dimension)
		for index in 5:
			_unit(dimension, Vector2(2.5 + index, 9.5))
		_profile = _profile.duplicate()
		var unit := _unit(dimension, Vector2(2.5, 2.5))
		var counts := _counter(unit)
		unit.move(_goal(dimension, Vector2(8.5, 2.5)))
		assert_int(_step_until(func() -> bool: return counts.finished > 0, 300)).override_failure_message(
			"%dD: the unit of the smaller group never arrived" % dimension).is_greater(0)
		after_test()


func test_signals_raised_by_a_listener_keep_the_registration_order() -> void:
	# A listener of the first unit frees the second, which also has a signal waiting, and makes the third
	# fail: the third is later in the order, so its signal still comes in this step.
	_make_world(SpatialDimension.DIM_2D)
	var units: Array[Node] = []
	for index in 4:
		units.append(_unit(SpatialDimension.DIM_2D, Vector2(2.5, 2.5 + 2.0 * index)))
	var log: Array[String] = []
	for index in units.size():
		units[index].movement_failed.connect(func(_reason: StringName) -> void: log.append("failed %d" % index))
	units[0].movement_failed.connect(func(_reason: StringName) -> void:
		units[1].free()
		units[2].mover.request("not a point"))
	units[2].movement_failed.connect(func(_reason: StringName) -> void:
		if log.count("failed 0") == 1:
			units[0].mover.request("not a point"))
	for index: int in [3, 1, 0]:
		units[index].mover.request("not a point")
	_system.step(DELTA)
	assert_array(log).is_equal(["failed 0", "failed 2", "failed 3"])
	# An earlier unit waits for the next step.
	units[0].movement_failed.disconnect(units[0].movement_failed.get_connections()[1].callable)
	_system.step(DELTA)
	assert_array(log).is_equal(["failed 0", "failed 2", "failed 3", "failed 0"])


func test_a_mover_keeps_its_state_when_it_leaves_and_rejoins_the_system() -> void:
	_make_world(SpatialDimension.DIM_2D)
	var other := _unit(SpatialDimension.DIM_2D, Vector2(2.5, 9.5))
	var unit := _unit(SpatialDimension.DIM_2D, Vector2(2.5, 2.5))
	var counts := _counter(unit)
	unit.move(Vector2(12.5, 2.5))
	_step_until(func() -> bool: return false, 20)
	var mover: UnitMover = unit.mover
	var before := [mover.velocity, mover.facing, mover.cursor, mover.max_speed, mover.state, mover.path]
	_system.unregister(mover)
	assert_array([mover.velocity, mover.facing, mover.cursor, mover.max_speed, mover.state, mover.path]).is_equal(before)
	# The freed slot goes to another unit, which must not inherit anything.
	var fresh := _unit(SpatialDimension.DIM_2D, Vector2(2.5, 6.5))
	assert_vector(fresh.mover.velocity).is_equal(Vector2.ZERO)
	assert_int(fresh.mover.state).is_equal(UnitMover.State.IDLE)
	_system.register(mover)
	assert_array([mover.velocity, mover.facing, mover.cursor, mover.max_speed, mover.state, mover.path]).is_equal(before)
	assert_int(_step_until(func() -> bool: return counts.finished > 0, 300)).is_greater(0)
	assert_vector(_sim(other)).is_equal(Vector2(2.5, 9.5))


func test_a_crowd_around_one_goal_finishes_instead_of_jostling_forever() -> void:
	_make_world(SpatialDimension.DIM_2D)
	var units: Array[Node] = []
	var finished := [0]
	for i in 4:
		var unit := _unit(SpatialDimension.DIM_2D, Vector2(2.5 + i % 2, 2.5 + i / 2))
		unit.movement_finished.connect(func() -> void: finished[0] += 1)
		units.append(unit)
	for unit in units:
		unit.move(Vector2(12.5, 6.5))
	assert_int(_step_until(func() -> bool: return finished[0] == 4, 1200)).is_greater(0)
	for unit in units:
		assert_float(_sim(unit).distance_to(Vector2(12.5, 6.5))).is_less_equal(_profile.arrival_radius)


func test_2d_and_3d_units_follow_the_same_trajectory() -> void:
	var walls: Array[Vector2i] = []
	for y in range(0, 9):
		walls.append(Vector2i(10, y))
	var trajectories := {}
	for dimension: int in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		_make_world(dimension, walls)
		var unit := _unit(dimension, Vector2(7.5, 3.5))
		unit.move(_goal(dimension, Vector2(13.5, 3.5)))
		var points := PackedVector2Array()
		for tick in 400:
			_system.step(DELTA)
			points.append(_sim(unit))
		trajectories[dimension] = points
		after_test()
	var flat: PackedVector2Array = trajectories[SpatialDimension.DIM_2D]
	var spatial: PackedVector2Array = trajectories[SpatialDimension.DIM_3D]
	for tick in flat.size():
		assert_vector(spatial[tick]).is_equal_approx(flat[tick], Vector2(0.0005, 0.0005))


func test_facing_follows_the_movement_and_is_smoothed() -> void:
	for dimension: int in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		_make_world(dimension)
		var unit := _unit(dimension, Vector2(2.5, 5.5))
		unit.move(_goal(dimension, Vector2(12.5, 5.5)))
		_step_until(func() -> bool: return false, 30)
		assert_vector(unit.spatial.get_forward()).is_equal_approx(Vector2.RIGHT, Vector2(0.01, 0.01))
		# A sudden turn: the smoothed facing lags behind the velocity for a few ticks.
		unit.move(_goal(dimension, Vector2(unit.spatial.get_sim_position().x, 10.5)))
		_step_until(func() -> bool: return false, 3)
		var forward: Vector2 = unit.spatial.get_forward()
		var heading: Vector2 = unit.mover.velocity.normalized()
		assert_float(absf(forward.angle_to(heading))).is_greater(0.05)
		_step_until(func() -> bool: return false, 40)
		assert_vector(unit.spatial.get_forward()).is_equal_approx(Vector2.DOWN, Vector2(0.05, 0.05))
		after_test()


func test_passive_movement_signals_when_pushed_apart() -> void:
	_make_world(SpatialDimension.DIM_3D)
	var a := _unit(SpatialDimension.DIM_3D, Vector2(5.5, 5.5))
	var b := _unit(SpatialDimension.DIM_3D, Vector2(5.6, 5.5))
	var counts_a := _counter(a)
	_step_until(func() -> bool: return counts_a.passive_started > 0, 10)
	assert_int(counts_a.passive_started).is_equal(1)
	assert_int(_step_until(func() -> bool: return counts_a.passive_finished > 0, 600)).is_greater(0)
	assert_float(_sim(a).distance_to(_sim(b))).is_greater_equal(_profile.separation_radius - 0.01)
	assert_int(counts_a.passive_started).is_equal(1)
	assert_int(counts_a.finished).is_equal(0)


func test_a_duplicated_unit_moves() -> void:
	# Regression for #48: a duplicated unit did not move.
	_make_world(SpatialDimension.DIM_3D)
	var original := _unit(SpatialDimension.DIM_3D, Vector2(2.5, 2.5))
	var copy: UnitEntity = original.duplicate()
	copy.position = Vector3(2.5, 0.25, 8.5)
	_world.add_child(copy)
	assert_int(_system.get_mover_count()).is_equal(2)
	var counts := _counter(copy)
	copy.move(Vector3(12.5, 0.0, 8.5))
	assert_int(_step_until(func() -> bool: return counts.finished > 0, 600)).is_greater(0)
	assert_float(_sim(copy).distance_to(Vector2(12.5, 8.5))).is_less_equal(_profile.arrival_tolerance)
	assert_vector(_sim(original)).is_equal_approx(Vector2(2.5, 2.5), Vector2(0.0001, 0.0001))


func test_unit_scene_has_no_agent_dependency_and_leaving_the_tree_unregisters() -> void:
	_make_world(SpatialDimension.DIM_2D)
	var unit := _unit(SpatialDimension.DIM_2D, Vector2(2.5, 2.5))
	assert_int(unit.find_children("*", "NavigationAgent2D", true, false).size()).is_equal(0)
	assert_int(_system.get_mover_count()).is_equal(1)
	_world.remove_child(unit)
	assert_int(_system.get_mover_count()).is_equal(0)
	_world.add_child(unit)
	assert_int(_system.get_mover_count()).is_equal(1)
	unit.queue_free()
	await get_tree().process_frame
	_system.step(DELTA)
	assert_int(_system.get_mover_count()).is_equal(0)


func test_profile_timer_settings_are_validated() -> void:
	var profile := MovementProfile.new()
	assert_bool(profile.is_valid()).is_true()
	profile.stuck_window_ticks = -1
	profile.stuck_speed_fraction = NAN
	profile.rest_speed = -1.0
	assert_int(profile.get_warnings().size()).is_equal(3)


func test_3d_sandbox_soldier_walks_to_an_order_through_the_navmesh_backend() -> void:
	var scene: Node = (load("res://demo/sandbox/sandbox_3d.tscn") as PackedScene).instantiate()
	add_child(scene)
	var soldier: UnitEntity = scene.find_children("*", "UnitEntity", true, false)[0]
	var counts := _counter(soldier)
	var goal := soldier.global_position + Vector3(3, 0, 2)
	await _await_sandbox_navmesh(scene, goal)
	soldier._on_command_issued("move", goal, {})
	assert_str(soldier.state_machine.current_state.name).is_equal("Move")
	for i in 600:
		if counts.finished > 0 or not counts.failed.is_empty():
			break
		await get_tree().physics_frame
	assert_array(counts.failed).is_empty()
	assert_int(counts.finished).is_equal(1)
	assert_float(Vector2(soldier.global_position.x, soldier.global_position.z).distance_to(Vector2(goal.x, goal.z))).is_less(0.2)
	assert_str(soldier.state_machine.current_state.name).is_equal("Idle")
	remove_child(scene)
	scene.free()


func test_movement_demo_moves_its_units_in_2d_and_3d() -> void:
	for path: String in ["res://demo/movement/movement_2d.tscn", "res://demo/movement/movement_3d.tscn"]:
		var demo: Node = (load(path) as PackedScene).instantiate()
		add_child(demo)
		demo.movement.auto_step = false
		var finished := [0]
		for unit: Node in demo.units:
			assert_int(unit.find_children("*", "NavigationAgent*", true, false).size()).is_equal(0)
			unit.movement_finished.connect(func() -> void: finished[0] += 1)
		demo.move_all(Vector2(34.5, 4.5))
		for tick in 3000:
			demo.movement.step(DELTA)
			if finished[0] == demo.units.size():
				break
		assert_int(finished[0]).override_failure_message("%s: %d units arrived" % [path, finished[0]]).is_equal(demo.units.size())
		remove_child(demo)
		demo.free()


## A solid wall on x = 10 for the full grid height.
func _full_wall() -> Array[Vector2i]:
	var walls: Array[Vector2i] = []
	for y in HEIGHT:
		walls.append(Vector2i(10, y))
	return walls


## Units (by index) whose position is in a blocked cell or off the grid.
func _units_in_walls(units: Array[Node], walls: Array[Vector2i]) -> Array:
	var inside := []
	for index in units.size():
		var position := _sim(units[index])
		var cell := Vector2i(position.floor())
		if cell in walls or cell.x < 0 or cell.y < 0 or cell.x >= WIDTH or cell.y >= HEIGHT:
			inside.append([index, position])
	return inside


func test_a_crowd_pushed_against_a_wall_stays_out_of_it_and_finishes() -> void:
	# Review case: separation pushes a crowd ordered next to a wall into it; nothing may cross.
	var walls := _full_wall()
	for dimension: int in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		_make_world(dimension, walls)
		var units: Array[Node] = []
		var finished := [0]
		var failed := []
		for i in 9:
			var unit := _unit(dimension, Vector2(2.5 + i % 3, 4.5 + i / 3))
			unit.movement_finished.connect(func() -> void: finished[0] += 1)
			unit.movement_failed.connect(func(reason: StringName) -> void: failed.append(reason))
			units.append(unit)
		for unit in units:
			unit.move(_goal(dimension, Vector2(9.5, 5.5)))
		var ticks := -1
		for tick in 1800:
			_system.step(DELTA)
			var inside := _units_in_walls(units, walls)
			assert_array(inside).override_failure_message("%dD tick %d: units in the wall %s" % [dimension, tick, inside]).is_empty()
			if not inside.is_empty():
				break
			if finished[0] == units.size():
				ticks = tick
				break
		assert_array(failed).is_empty()
		assert_int(ticks).override_failure_message("%dD: only %d of 9 units finished" % [dimension, finished[0]]).is_greater(0)
		# Settled units stay out of the wall too.
		for tick in 300:
			_system.step(DELTA)
		assert_array(_units_in_walls(units, walls)).is_empty()
		after_test()


func test_idle_units_spreading_out_next_to_a_wall_stay_out_of_it() -> void:
	# Review case: passive separation pushes, with no order, toward a wall.
	var walls := _full_wall()
	for dimension: int in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		_make_world(dimension, walls)
		var units: Array[Node] = []
		for x: float in [9.8, 9.4, 9.0]:
			units.append(_unit(dimension, Vector2(x, 5.5)))
		for tick in 900:
			_system.step(DELTA)
			var inside := _units_in_walls(units, walls)
			assert_array(inside).override_failure_message("%dD tick %d: units in the wall %s" % [dimension, tick, inside]).is_empty()
			if not inside.is_empty():
				break
		# They did spread out (along the wall and away from it).
		assert_float(_sim(units[0]).distance_to(_sim(units[1]))).is_greater(0.5)
		after_test()


# M3-08: one movement owner. The MovementSystem is the only thing that moves a unit; the demo state
# machine only starts, stops, and observes orders.

## Steps `ticks` ticks and returns the largest distance `unit` moved in one tick.
func _largest_step(unit: Node, ticks: int) -> float:
	var largest := 0.0
	for tick in ticks:
		var before := _sim(unit)
		_system.step(DELTA)
		largest = maxf(largest, _sim(unit).distance_to(before))
		assert_float(unit.mover.velocity.length()).is_less_equal(_profile.max_speed * 1.0001)
	return largest


func test_ordering_twice_does_not_double_the_speed() -> void:
	var start := Vector2(2.5, 6.5)
	var goal := Vector2(17.5, 6.5)
	var limit := _profile.max_speed * DELTA * 1.0001
	for dimension: int in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		# Baseline: one order.
		_make_world(dimension)
		var once := _unit(dimension, start)
		var once_counts := _counter(once)
		once.move(_goal(dimension, goal))
		var once_ticks := _step_until(func() -> bool: return once_counts.finished > 0, 600)
		assert_int(once_ticks).is_greater(0)
		after_test()

		# The same order twice in one tick: same speed, same arrival tick, one finish.
		_make_world(dimension)
		var twice := _unit(dimension, start)
		var counts := _counter(twice)
		twice.move(_goal(dimension, goal))
		twice.move(_goal(dimension, goal))
		assert_int(_system.get_mover_count()).is_equal(1)
		assert_float(_largest_step(twice, 30)).override_failure_message(
			"%dD: a doubled order moved faster than max_speed" % dimension).is_less_equal(limit)
		# Ordered again while moving: the new order replaces the old one, it does not add to it.
		twice.move(_goal(dimension, goal))
		twice.move(_goal(dimension, goal))
		assert_float(_largest_step(twice, 30)).is_less_equal(limit)
		assert_int(_step_until(func() -> bool: return counts.finished > 0, 600)).is_greater(0)
		_step_until(func() -> bool: return false, 30)
		assert_int(counts.finished).is_equal(1)
		after_test()

		# Two orders in one tick arrive on the same tick as one order.
		_make_world(dimension)
		var same := _unit(dimension, start)
		var same_counts := _counter(same)
		same.move(_goal(dimension, goal))
		same.move(_goal(dimension, goal))
		assert_int(_step_until(func() -> bool: return same_counts.finished > 0, 600)).is_equal(once_ticks)
		after_test()


func _sandbox_soldier() -> Array:
	var scene: Node = (load("res://demo/sandbox/sandbox_3d.tscn") as PackedScene).instantiate()
	add_child(scene)
	var soldier: UnitEntity = scene.find_children("*", "UnitEntity", true, false)[0]
	var goal := soldier.global_position + Vector3(3, 0, 2)
	await _await_sandbox_navmesh(scene, goal)
	return [scene, soldier, goal]


## Waits until the navigation map serves `scene`'s own navmesh region at `goal`; the map serves it a
## synchronization or two after the scene enters. Any owner is not enough (#280): a sandbox freed just
## before is still served for those synchronizations, then the map serves an iteration with neither
## region, and an order answered then fails with `unreachable`.
func _await_sandbox_navmesh(scene: Node, goal: Vector3) -> void:
	var region: NavigationRegion3D = scene.find_children("*", "NavigationRegion3D", true, false)[0]
	var map := region.get_world_3d().navigation_map
	for i in 60:
		if NavigationServer3D.map_get_closest_point_owner(map, goal) == region.get_rid():
			return
		await get_tree().physics_frame
	fail("the navigation map never served the sandbox's navmesh region")


func test_sandbox_navmesh_wait_returns_once_the_new_region_is_served() -> void:
	# A sandbox freed just before the next one enters is still served for a synchronization or two.
	var previous: Array = await _sandbox_soldier()
	remove_child(previous[0])
	previous[0].free()
	var setup: Array = await _sandbox_soldier()
	var scene: Node = setup[0]
	var soldier: UnitEntity = setup[1]
	var goal: Vector3 = setup[2]
	var backend: Node = scene.get_node("NavigationBackend")
	# From the end of the wait, every tick has a path to the goal: an order never gets `unreachable`.
	var unreachable: Array[int] = []
	for i in 10:
		if (backend.find_path(soldier.global_position, goal) as PackedVector3Array).is_empty():
			unreachable.append(i)
		await get_tree().physics_frame
	assert_array(unreachable).override_failure_message(
		"no path on ticks %s after the wait" % [unreachable]).is_empty()
	remove_child(scene)
	scene.free()


func _flat(point: Vector3) -> Vector2:
	return Vector2(point.x, point.z)


func test_soldier_state_machine_moves_and_returns_to_idle_with_one_speed() -> void:
	var setup: Array = await _sandbox_soldier()
	var scene: Node = setup[0]
	var soldier: UnitEntity = setup[1]
	var goal: Vector3 = setup[2]
	var states: Array[String] = []
	soldier.state_machine.state_changed.connect(func(state_name: String) -> void: states.append(state_name))
	var counts := _counter(soldier)
	var limit := soldier.movement_profile.max_speed / float(Engine.physics_ticks_per_second) * 1.02
	# The demo MoveState has no speed of its own; the profile is the only one.
	var move_state := soldier.state_machine.get_state("move")
	assert_bool("speed" in move_state).is_false()
	assert_bool("acceleration" in move_state).is_false()
	assert_int(soldier.find_children("*", "NavigationAgent*", true, false).size()).is_equal(0)

	# Two commands in a row: the state machine enters move twice, the unit keeps one speed.
	soldier._on_command_issued("move", goal, {})
	soldier._on_command_issued("move", goal, {})
	assert_array(states).contains_exactly(["move", "move"])
	assert_str(soldier.state_machine.current_state.name).is_equal("Move")
	assert_bool(soldier.is_moving()).is_true()
	var largest := 0.0
	for i in 600:
		var before := _flat(soldier.global_position)
		await get_tree().physics_frame
		largest = maxf(largest, _flat(soldier.global_position).distance_to(before))
		if counts.finished > 0 or not counts.failed.is_empty():
			break
	assert_array(counts.failed).is_empty()
	assert_int(counts.finished).is_equal(1)
	assert_float(largest).override_failure_message(
		"the soldier moved %f m in one tick; the limit is %f" % [largest, limit]).is_less_equal(limit)
	# Movement finished: back to idle, exactly once.
	assert_array(states).contains_exactly(["move", "move", "idle"])
	assert_str(soldier.state_machine.current_state.name).is_equal("Idle")

	# An idle command while moving stops the unit through the movement API.
	soldier._on_command_issued("move", goal + Vector3(-4, 0, -2), {})
	for i in 10:
		await get_tree().physics_frame
	assert_bool(soldier.is_moving()).is_true()
	soldier._on_command_issued("idle", null, {})
	assert_str(soldier.state_machine.current_state.name).is_equal("Idle")
	assert_bool(soldier.is_moving()).is_false()
	assert_float(soldier.mover.velocity.length()).is_equal(0.0)
	var stopped_at := _flat(soldier.global_position)
	for i in 30:
		await get_tree().physics_frame
	assert_float(_flat(soldier.global_position).distance_to(stopped_at)).is_less(0.05)
	assert_int(counts.finished).is_equal(1)
	assert_array(states).contains_exactly(["move", "move", "idle", "move", "idle"])
	remove_child(scene)
	scene.free()


func _scenes_under(dir_path: String, found: Array[String]) -> void:
	for file: String in DirAccess.get_files_at(dir_path):
		if file.ends_with(".tscn"):
			found.append(dir_path.path_join(file))
	for sub: String in DirAccess.get_directories_at(dir_path):
		_scenes_under(dir_path.path_join(sub), found)


## #48 reproduction: the unit the report built. soldier.tscn is copied to its own scene file the way the
## editor's Duplicate does (new file, no shared uid, the embedded mesh and collider copied with it), the
## capsule mesh and collider become cylinders, and the root is renamed Collector. The movement profile stays
## the shared external soldier_movement.tres, as a duplicate keeps it.
func _collector_scene() -> PackedScene:
	var text := FileAccess.get_file_as_string("res://demo/common/scenes/entities/units/soldier.tscn")
	var header := RegEx.create_from_string(" uid=\"uid://[a-z0-9]+\"\\]").search(text)
	text = text.replace(header.get_string(), "]")
	text = text.replace("CapsuleShape3D", "CylinderShape3D").replace("CapsuleMesh", "CylinderMesh")
	text = text.replace("[node name=\"Soldier\" ", "[node name=\"Collector\" ")
	var path := "user://collector_%d.tscn" % OS.get_process_id()
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()
	var scene := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return scene


func test_a_collector_duplicated_from_the_soldier_moves_with_a_shared_or_unique_profile() -> void:
	# #48: "I duplicated Soldier, changed the mesh and collision to a cylinder and the name to Collector;
	# it gets the move command and enters the move state, but does not move."
	var collector_scene := _collector_scene()
	assert_object(collector_scene).is_not_null()
	for unique_profile: bool in [false, true]:
		var scene: Node = (load("res://demo/sandbox/sandbox_3d.tscn") as PackedScene).instantiate()
		add_child(scene)
		var soldier: UnitEntity = scene.find_children("*", "UnitEntity", true, false)[0]
		var collector: UnitEntity = collector_scene.instantiate()
		assert_str(collector.name).is_equal("Collector")
		assert_object((collector.get_node("CollisionShape3D") as CollisionShape3D).shape).is_instanceof(CylinderShape3D)
		assert_object((collector.get_node("MeshInstance3D") as MeshInstance3D).mesh).is_instanceof(CylinderMesh)
		assert_object(collector.movement_profile).is_same(soldier.movement_profile)
		if unique_profile:
			collector.movement_profile = collector.movement_profile.duplicate()  # the inspector's Make Unique
			assert_object(collector.movement_profile).is_not_same(soldier.movement_profile)
		collector.position = soldier.global_position + Vector3(0, 0, 3)
		scene.get_node("Entities").add_child(collector)
		var variant := "unique profile" if unique_profile else "shared profile"
		var goal := collector.global_position + Vector3(3, 0, 2)
		await _await_sandbox_navmesh(scene, goal)
		var counts := _counter(collector)
		var start := _flat(collector.global_position)
		collector._on_command_issued("move", goal, {})
		assert_str(collector.state_machine.current_state.name).is_equal("Move")
		for i in 600:
			if counts.finished > 0 or not counts.failed.is_empty():
				break
			await get_tree().physics_frame
		assert_array(counts.failed).override_failure_message("collector (%s) failed: %s" % [variant, counts.failed]).is_empty()
		assert_int(counts.finished).override_failure_message("collector (%s) never arrived" % variant).is_equal(1)
		assert_float(_flat(collector.global_position).distance_to(start)).is_greater(3.0)
		assert_float(_flat(collector.global_position).distance_to(_flat(goal))).is_less(0.2)
		assert_str(collector.state_machine.current_state.name).is_equal("Idle")
		# The original soldier is not moved by its duplicate's order.
		assert_bool(soldier.is_moving()).is_false()
		remove_child(scene)
		scene.free()
		await get_tree().physics_frame


func test_no_addon_or_demo_scene_has_a_navigation_agent() -> void:
	var scenes: Array[String] = []
	_scenes_under("res://addons/cohors", scenes)
	_scenes_under("res://demo", scenes)
	assert_array(scenes).is_not_empty()
	var with_agent: Array[String] = []
	for path: String in scenes:
		var text := FileAccess.get_file_as_string(path)
		if text.contains("type=\"NavigationAgent2D\"") or text.contains("type=\"NavigationAgent3D\""):
			with_agent.append(path)
	assert_array(with_agent).is_empty()
