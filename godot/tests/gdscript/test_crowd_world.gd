extends GdUnitTestSuite
## M3-09: the choke-point crowd. A small crowd (the CI smoke variant) crosses the wall through the gap
## in 2D and 3D with either steering backend and finishes its legs without deadlock; the same seed
## repeats exactly; and the benchmark scenarios (crowd_2d, crowd_3d) run the same world and report the
## route. The bound variant (#357) takes the attribute read path and moves exactly as unbound; above
## LANE_UNITS units the map gets a second lane with its own group order. The 1,000- and 2,000-unit
## results are benchmarks (docs/performance/crowd), not unit tests.

const SMOKE_UNITS := 60
## The smoke variant finishes in a few seconds; this is its time limit, with a wide margin for a
## loaded CI runner.
const SMOKE_LIMIT_MSEC := 30000


func _world(dimension: int, units: int, steering: int, seed_value := 1, bound := false) -> CrowdWorld:
	var world := CrowdWorld.new()
	world.dimension = dimension
	world.unit_count = units
	world.seed = seed_value
	world.steering_backend = steering
	world.bound_attributes = bound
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
func _positions_after(seed_value: int, ticks: int, bound := false) -> PackedVector2Array:
	var world := _world(SpatialDimension.DIM_2D, 30, MovementProfile.STEERING_MANAGED, seed_value, bound)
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


func test_the_bound_variant_reads_every_unit_through_attributes() -> void:
	var world := _world(SpatialDimension.DIM_2D, SMOKE_UNITS, MovementProfile.STEERING_MANAGED, 1, true)
	assert_str(world.get_error()).is_empty()
	assert_object(world.attributes).is_not_null()
	assert_object(world.movement.get_attributes()).is_same(world.attributes)
	var entities := PackedInt64Array()
	for unit in world.units:
		entities.append(unit.entity_id)
	# Every unit is known to the set and carries the x1.0 movement_speed modifier.
	var factors: PackedFloat32Array = world.attributes.evaluate_batch(entities, CrowdWorld.MOVEMENT_SPEED)
	assert_int(factors.size()).is_equal(SMOKE_UNITS)
	for factor in factors:
		assert_float(factor).is_equal(CrowdWorld.BOUND_FACTOR)
	world.step()
	for unit in world.units:
		assert_float(unit.mover.max_speed).is_equal(world.profile.max_speed)
	assert_str(_run(world, 2)).is_empty()
	for result in world.legs:
		assert_int(result.finished).is_equal(SMOKE_UNITS)


func test_the_bound_variant_moves_exactly_as_unbound() -> void:
	var unbound := _positions_after(5, 200)
	var bound := _positions_after(5, 200, true)
	assert_array(bound).is_equal(unbound)


func test_the_unbound_world_has_no_attribute_binding() -> void:
	var world := _world(SpatialDimension.DIM_2D, 10, MovementProfile.STEERING_MANAGED)
	assert_object(world.attributes).is_null()
	assert_object(world.movement.get_attributes()).is_null()


func test_one_lane_up_to_the_slot_limit_then_two() -> void:
	assert_int(CrowdWorld.lane_count(1)).is_equal(1)
	assert_int(CrowdWorld.lane_count(CrowdWorld.LANE_UNITS)).is_equal(1)
	assert_int(CrowdWorld.lane_count(CrowdWorld.LANE_UNITS + 1)).is_equal(2)
	assert_int(CrowdWorld.lane_count(2 * CrowdWorld.LANE_UNITS)).is_equal(2)
	assert_int(CrowdWorld.lane_count(CrowdWorld.MAX_UNITS)).is_equal(CrowdWorld.MAX_LANES)
	assert_int(CrowdWorld.map_height(1)).is_equal(CrowdWorld.HEIGHT)
	assert_int(CrowdWorld.map_height(2)).is_equal(2 * CrowdWorld.HEIGHT + CrowdWorld.DIVIDER)
	var world := _world(SpatialDimension.DIM_2D, 10, MovementProfile.STEERING_MANAGED)
	assert_int(world.lanes).is_equal(1)


## Above LANE_UNITS, each lane holds half the crowd and its own group order: every unit spawns and is
## ordered inside its lane. Only the build and the orders are checked; the full route at this size is
## the 2,000-unit benchmark.
func test_two_lanes_split_the_crowd_and_order_each_lane_on_its_own() -> void:
	var count := CrowdWorld.LANE_UNITS + 2
	var world := _world(SpatialDimension.DIM_2D, count, MovementProfile.STEERING_MANAGED)
	assert_str(world.get_error()).is_empty()
	assert_int(world.lanes).is_equal(2)
	assert_int(world.units.size()).is_equal(count)
	assert_int(world.failed).is_equal(0)
	var lane_top := CrowdWorld.lane_offset(1).y
	assert_float(lane_top).is_equal(float(CrowdWorld.HEIGHT + CrowdWorld.DIVIDER))
	var half := floori(count / 2.0)
	for index in count:
		var unit: Node = world.units[index]
		var position: Vector2 = unit.spatial.get_sim_position()
		var target: Vector2 = unit.mover.target
		if index < half:
			assert_float(position.y).is_less(float(CrowdWorld.HEIGHT))
			assert_float(target.y).is_less(float(CrowdWorld.HEIGHT))
		else:
			assert_float(position.y).is_greater(lane_top)
			assert_float(target.y).is_greater(lane_top)
		assert_float(target.x).is_greater(float(CrowdWorld.WALL_X + CrowdWorld.WALL_THICKNESS))
	assert_str(world.step()).is_empty()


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
		assert_str(scenario.configure({"unit_count": 40, "steering": "managed", "run_index": 2, "variant": "bound"})).is_empty()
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
		assert_int(manifest.movement_states.idle + manifest.movement_states.pending + manifest.movement_states.moving).is_equal(40)
		assert_int(manifest.legs[0].finished).is_equal(40)
		assert_str(manifest.steering).is_equal("managed")
		assert_int(manifest.run_index).is_equal(2)
		assert_str(manifest.variant).is_equal("bound")
		assert_int(manifest.map.lanes).is_equal(1)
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
	assert_str(scenario.configure({"variant": "half"})).is_not_empty()
	assert_str(scenario.configure({"unit_count": 1000, "steering": "native"})).is_empty()
	assert_str(scenario.configure({"unit_count": 2000, "variant": "bound"})).is_empty()
	assert_str(scenario.variant).is_equal("bound")
	assert_str(scenario.configure({"variant": "unbound"})).is_empty()
	assert_str(scenario.variant).is_equal("unbound")
