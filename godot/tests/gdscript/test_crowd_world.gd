extends GdUnitTestSuite
## M3-09: the choke-point crowd. A small crowd (the CI smoke variant) crosses the wall through the gap
## in 2D and 3D with either steering backend and finishes its legs without deadlock; the same seed
## repeats exactly; and the benchmark scenarios (crowd_2d, crowd_3d) run the same world and report the
## route. The 1,000-unit result is a benchmark (docs/performance/crowd), not a unit test.

const SMOKE_UNITS := 60
## The smoke variant finishes in a few seconds; this is its time limit, with a wide margin for a
## loaded CI runner.
const SMOKE_LIMIT_MSEC := 30000


func _world(dimension: int, units: int, steering: int, seed_value := 1) -> CrowdWorld:
	var world := CrowdWorld.new()
	world.dimension = dimension
	world.unit_count = units
	world.seed = seed_value
	world.steering_backend = steering
	world.auto_step = false
	world.visible_units = false
	add_child(world)
	auto_free(world)
	return world


## One world per tree: units register with the first EntityRegistry in it. Frees the world now, so
## the next one in the same test starts clean.
func _free_world(world: CrowdWorld) -> void:
	remove_child(world)
	world.free()


## Positions after `ticks` ticks of a fresh world.
func _positions_after(seed_value: int, ticks: int) -> PackedVector2Array:
	var world := _world(SpatialDimension.DIM_2D, 30, MovementProfile.STEERING_MANAGED, seed_value)
	for tick in ticks:
		world.step()
	var positions := world.get_positions()
	_free_world(world)
	return positions


## Steps until `legs` legs are done or the world errors; returns the error.
func _run(world: CrowdWorld, legs: int) -> String:
	var error := ""
	var guard := 0
	while error.is_empty() and world.legs.size() < legs and guard < 6000:
		error = world.step()
		guard += 1
	return error


func _native_available() -> bool:
	if ClassDB.class_exists(&"CohorsSteering"):
		return true
	assert_bool(OS.get_environment("COHORS_REQUIRE_NATIVE") == "1").override_failure_message(
		"CohorsSteering is not loaded; build native/ first (COHORS_REQUIRE_NATIVE=1)").is_false()
	return false


func test_2d_crowd_crosses_the_choke_point_and_returns() -> void:
	var started := Time.get_ticks_msec()
	var world := _world(SpatialDimension.DIM_2D, SMOKE_UNITS, MovementProfile.STEERING_MANAGED)
	assert_bool(world.is_built()).is_true()
	assert_str(_run(world, 2)).is_empty()
	assert_int(world.legs.size()).is_equal(2)
	for result in world.legs:
		assert_int(result.finished).is_equal(SMOKE_UNITS)
		assert_int(result.failed).is_equal(0)
	assert_int(Time.get_ticks_msec() - started).is_less(SMOKE_LIMIT_MSEC)


func test_3d_crowd_crosses_the_choke_point_and_returns() -> void:
	var started := Time.get_ticks_msec()
	var world := _world(SpatialDimension.DIM_3D, SMOKE_UNITS, MovementProfile.STEERING_MANAGED)
	assert_str(_run(world, 2)).is_empty()
	for result in world.legs:
		assert_int(result.finished).is_equal(SMOKE_UNITS)
		assert_int(result.failed).is_equal(0)
	assert_int(Time.get_ticks_msec() - started).is_less(SMOKE_LIMIT_MSEC)


func test_units_end_on_the_far_side_of_the_wall() -> void:
	var world := _world(SpatialDimension.DIM_2D, SMOKE_UNITS, MovementProfile.STEERING_MANAGED)
	assert_str(_run(world, 1)).is_empty()
	for position in world.get_positions():
		assert_float(position.x).is_greater(float(CrowdWorld.WALL_X + CrowdWorld.WALL_THICKNESS))


func test_native_steering_completes_the_route() -> void:
	if not _native_available():
		return
	for dimension in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		var world := _world(dimension, SMOKE_UNITS, MovementProfile.STEERING_NATIVE)
		assert_str(_run(world, 2)).is_empty()
		assert_str(world.get_steering_implementation()).is_equal("native")
		assert_str(world.get_neighbor_index_implementation()).is_equal("native")
		assert_int(world.legs[0].finished).is_equal(SMOKE_UNITS)
		_free_world(world)


func test_managed_steering_uses_the_managed_index() -> void:
	var world := _world(SpatialDimension.DIM_2D, 10, MovementProfile.STEERING_MANAGED)
	world.step()
	assert_str(world.get_steering_implementation()).is_equal("managed")
	assert_str(world.get_neighbor_index_implementation()).is_equal("managed")


func test_the_same_seed_repeats_exactly_and_another_seed_differs() -> void:
	var first := _positions_after(7, 200)
	var second := _positions_after(7, 200)
	var other := _positions_after(8, 200)
	assert_array(first).is_equal(second)
	assert_array(first).is_not_equal(other)


func test_a_leg_that_does_not_finish_is_a_deadlock_error() -> void:
	var world := CrowdWorld.new()
	world.dimension = SpatialDimension.DIM_2D
	world.unit_count = 20
	world.auto_step = false
	world.visible_units = false
	world.leg_time_limit = 1.0
	add_child(world)
	auto_free(world)
	var error := _run(world, 1)
	assert_str(error).contains("deadlock")
	assert_int(world.finished).is_less(20)
	# The world stays stopped.
	assert_str(world.step()).is_equal(error)


func test_scenario_runs_the_world_and_reports_the_route() -> void:
	for scenario: CrowdScenario in [load("res://benchmarks/scenarios/crowd_2d.gd").new(), load("res://benchmarks/scenarios/crowd_3d.gd").new()]:
		assert_str(scenario.configure({"unit_count": 40, "steering": "managed", "run_index": 2})).is_empty()
		var root := Node.new()
		add_child(root)
		assert_str(scenario.setup(root, 3)).is_empty()
		await get_tree().process_frame
		var error := ""
		var ticks := 0
		while error.is_empty() and scenario.get_manifest().legs.is_empty() and ticks < 4000:
			error = scenario.tick()
			ticks += 1
		assert_str(error).is_empty()
		var manifest: Dictionary = scenario.get_manifest()
		assert_bool(manifest.route_complete).is_true()
		assert_int(manifest.unit_count).is_equal(40)
		assert_int(manifest.legs[0].finished).is_equal(40)
		assert_str(manifest.steering).is_equal("managed")
		assert_int(manifest.run_index).is_equal(2)
		assert_float(scenario.get_load_ms()).is_greater_equal(0.0)
		assert_array(scenario.get_system_timings().keys()).contains_exactly(MovementSystem.STEP_PHASES)
		scenario.teardown()
		remove_child(root)
		root.free()


func test_scenario_rejects_bad_options() -> void:
	var scenario: CrowdScenario = load("res://benchmarks/scenarios/crowd_2d.gd").new()
	assert_str(scenario.configure({"unit_count": 0})).is_not_empty()
	assert_str(scenario.configure({"unit_count": CrowdWorld.MAX_UNITS + 1})).is_not_empty()
	assert_str(scenario.configure({"steering": "gpu"})).is_not_empty()
	assert_str(scenario.configure({"unit_count": 1000, "steering": "native"})).is_empty()
