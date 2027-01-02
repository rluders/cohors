extends GdUnitTestSuite
## M4-09: the 5,000-unit simulation demo at its CI smoke size. Units spawn, move through the gap, stay
## selectable and commandable by ID, and are drawn by one MultiMesh with no per-unit node, in 2D and 3D;
## the same seed repeats exactly; and the benchmark scenarios report the stages separately. The 5,000-unit
## result is a benchmark (docs/performance/simulation-demo), not a unit test.

const SMOKE_UNITS := 200
const SMOKE_TICKS := 90
## The smoke variant runs in a few seconds; this is its time limit, with a wide margin for a loaded CI runner.
const SMOKE_LIMIT_MSEC := 60000


func _world(dimension: int, units: int, interactive := false, seed_value := 1) -> SimulationDemoWorld:
	var world := SimulationDemoWorld.new()
	world.dimension = dimension
	world.unit_count = units
	world.seed = seed_value
	world.auto_step = false
	world.scenery = false
	world.interactive = interactive
	add_child(world)
	auto_free(world)
	assert_str(world.build()).is_empty()
	return world


func _run(world: SimulationDemoWorld, ticks: int) -> void:
	for tick in ticks:
		assert_str(world.step()).is_empty()
		world.present(0.5)


func _positions_after(seed_value: int, ticks: int) -> PackedVector2Array:
	var world := _world(SpatialDimension.DIM_2D, 60, false, seed_value)
	_run(world, ticks)
	var positions: PackedVector2Array = world.sim.get_snapshot().get_positions()
	remove_child(world)
	world.free()
	return positions


func test_units_spawn_move_and_are_drawn_by_one_multimesh() -> void:
	for dimension in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		var started := Time.get_ticks_msec()
		var world := _world(dimension, SMOKE_UNITS)
		assert_int(world.sim.get_unit_count()).is_equal(SMOKE_UNITS)
		var before: PackedVector2Array = world.sim.get_snapshot().get_positions()
		_run(world, SMOKE_TICKS)
		var after: PackedVector2Array = world.sim.get_snapshot().get_positions()
		var moved := 0
		for i in SMOKE_UNITS:
			if after[i].distance_to(before[i]) > 1.0:
				moved += 1
		assert_int(moved).is_greater(SMOKE_UNITS / 2)
		assert_int(world.backend.instance_count()).is_equal(SMOKE_UNITS)
		assert_int(world.backend.dropped).is_equal(0)
		assert_int(Time.get_ticks_msec() - started).is_less(SMOKE_LIMIT_MSEC)
		remove_child(world)
		world.free()


func test_the_node_count_does_not_grow_with_the_unit_count() -> void:
	for dimension in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		var small := _world(dimension, 20)
		var small_nodes := small.node_count()
		remove_child(small)
		small.free()
		var large := _world(dimension, SMOKE_UNITS)
		assert_int(large.node_count()).is_equal(small_nodes)
		remove_child(large)
		large.free()


func test_the_same_seed_repeats_exactly_and_another_seed_differs() -> void:
	var first := _positions_after(7, 60)
	var again := _positions_after(7, 60)
	assert_array(first).is_equal(again)
	assert_array(_positions_after(8, 60)).is_not_equal(first)


func test_the_group_order_crosses_the_wall_through_the_gap() -> void:
	var world := _world(SpatialDimension.DIM_2D, 40)
	var guard := 0
	while world.legs.is_empty() and guard < 3000:
		assert_str(world.step()).is_empty()
		guard += 1
	assert_int(world.legs.size()).is_greater(0)
	assert_int(world.legs[0].arrived).is_greater_equal(int(ceil(40 * SimulationDemoWorld.ARRIVED_SHARE)))
	assert_bool(world.legs[0].timed_out).is_false()


func test_units_stay_selectable_and_commandable_by_id() -> void:
	for dimension in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		var world := _world(dimension, SMOKE_UNITS, true)
		_run(world, 10)
		# The spatial index finds every unit; the selection takes IDs, never Nodes.
		var everyone := world.sim.query_rect(Rect2(0, 0, SimulationDemoWorld.WIDTH, SimulationDemoWorld.HEIGHT))
		assert_int(everyone.size()).is_equal(SMOKE_UNITS)
		var chosen: Array[int] = []
		chosen.assign(world.ids.slice(0, 50))
		world.selection.select_ids(chosen)
		assert_array(world.selection.get_selected_ids()).has_size(50)
		# One command for the whole selection reaches the world as one batch.
		var rejected_before := world.sim.get_rejected_commands()
		var command := Command.create(Command.MOVE, world.commands.team, world.selection.get_selected_ids(),
			EntityId.INVALID, Vector2(200.0, 20.0) if dimension == SpatialDimension.DIM_2D else Vector3(200.0, 0.0, 20.0))
		assert_bool(world.commands.enqueue(command)).is_true()
		world.commands.dispatch()
		assert_int(world.commands.sim_batch_count).is_equal(1)
		_run(world, 2)
		assert_int(world.sim.get_rejected_commands()).is_equal(rejected_before)
		remove_child(world)
		world.free()


func test_the_scenarios_report_the_stages_separately() -> void:
	for scenario_script in ["res://benchmarks/scenarios/simulation_demo_2d.gd", "res://benchmarks/scenarios/simulation_demo_3d.gd"]:
		var scenario: Object = load(scenario_script).new()
		assert_array(BenchmarkScenarioContract.missing_methods(scenario)).is_empty()
		assert_str(scenario.configure({"unit_count": 100})).is_empty()
		assert_int(scenario.get_unit_count()).is_equal(100)
		var holder := Node.new()
		add_child(holder)
		assert_str(scenario.setup(holder, 1)).is_empty()
		for tick in 5:
			assert_str(scenario.tick()).is_empty()
		var timings: Dictionary = scenario.get_system_timings()
		for key in ["sim_step", "snapshot_copy", "presentation_update", "stage_navigation_intent", "stage_steering", "stage_movement"]:
			assert_bool(timings.has(key)).is_true()
		assert_int(scenario.drain_tick_samples().size()).is_equal(5)
		var manifest: Dictionary = scenario.get_manifest()
		assert_int(manifest["unit_count"]).is_equal(100)
		assert_int(manifest["instances"]).is_equal(100)
		assert_str(manifest["presentation"]).is_equal("multimesh")
		scenario.teardown()
		holder.queue_free()
		await get_tree().process_frame
	var bad: Object = load("res://benchmarks/scenarios/simulation_demo_2d.gd").new()
	assert_str(bad.configure({"unit_count": 0})).is_not_empty()
	assert_str(bad.configure({"steering": "managed"})).is_not_empty()


func test_the_largest_supported_count_keeps_every_start_and_slot_inside_the_map() -> void:
	var last := SimulationDemoWorld.LANE_UNITS - 1
	for origin in [SimulationDemoWorld.LEFT_ORIGIN, SimulationDemoWorld.RIGHT_ORIGIN]:
		var point := SimulationDemoWorld.slot(last, origin)
		assert_float(point.x).is_between(0.0, SimulationDemoWorld.WIDTH - 0.5)
		assert_float(point.y).is_less(SimulationDemoWorld.HEIGHT - SimulationDemoWorld.SPAWN_JITTER)
	assert_float(SimulationDemoWorld.slot(SimulationDemoWorld.LANE_UNITS, SimulationDemoWorld.LEFT_ORIGIN).y).is_greater_equal(SimulationDemoWorld.HEIGHT - SimulationDemoWorld.SPAWN_JITTER)


func test_multilane_capacity_keeps_every_lane_start_and_slot_inside_the_map() -> void:
	var world := SimulationDemoWorld.new()
	world.unit_count = SimulationDemoWorld.MAX_UNITS
	world.lanes = SimulationDemoWorld.lane_count(world.unit_count)
	assert_int(world.lanes).is_equal(SimulationDemoWorld.MAX_LANES)
	assert_int(SimulationDemoWorld.map_height(world.lanes)).is_equal(
		world.lanes * SimulationDemoWorld.HEIGHT + (world.lanes - 1) * SimulationDemoWorld.DIVIDER)
	var units_per_lane := ceili(float(world.unit_count) / world.lanes)
	for lane in world.lanes:
		var first := lane * units_per_lane
		var last := mini(world.unit_count, first + units_per_lane) - 1
		for index in [first, last]:
			for origin in [SimulationDemoWorld.LEFT_ORIGIN, SimulationDemoWorld.RIGHT_ORIGIN]:
				var point := world.unit_slot(index, origin)
				var lane_top := lane * (SimulationDemoWorld.HEIGHT + SimulationDemoWorld.DIVIDER)
				assert_float(point.x).is_between(0.0, SimulationDemoWorld.WIDTH - 0.5)
				assert_float(point.y).is_greater_equal(lane_top + SimulationDemoWorld.SPAWN_JITTER)
				assert_float(point.y).is_less(lane_top + SimulationDemoWorld.HEIGHT - SimulationDemoWorld.SPAWN_JITTER)
				var spawned := point + Vector2(0.0, SimulationDemoWorld.SPAWN_JITTER)
				var target := world.unit_slot(index, origin)
				assert_float(spawned.y).is_less(lane_top + SimulationDemoWorld.HEIGHT)
				assert_float(target.y).is_less(lane_top + SimulationDemoWorld.HEIGHT)
	world.free()
