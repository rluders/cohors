extends GdUnitTestSuite
## M2-09: the C++ grid pathfinder (CohorsGridPathfinder) is equivalent to the C# GridPathfinder
## behind GridNavigationBackend. Skips when the extension is not built, unless
## COHORS_REQUIRE_NATIVE=1 (the CI native job), which makes absence fail.

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const GRID_BACKEND := "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"
const AUTO := 0
const MANAGED := 1
const NATIVE := 2

var _nodes: Array[Node] = []


func after_test() -> void:
	for node in _nodes:
		if is_instance_valid(node):
			node.free()
	_nodes.clear()


func _native_available() -> bool:
	if ClassDB.class_exists(&"CohorsGridPathfinder"):
		return true
	assert_bool(OS.get_environment("COHORS_REQUIRE_NATIVE") == "1").override_failure_message(
		"CohorsGridPathfinder is not loaded; build native/ first (COHORS_REQUIRE_NATIVE=1)").is_false()
	return false


func _random_grid(rng: RandomNumberGenerator, width: int, height: int) -> Resource:
	var cells := width * height
	var cost := PackedInt32Array()
	cost.resize(cells)
	var blocked := PackedByteArray()
	blocked.resize(cells)
	var elevation := PackedFloat32Array()
	elevation.resize(cells)
	var density := rng.randf_range(0.05, 0.35)
	for i in cells:
		blocked[i] = 1 if rng.randf() < density else 0
		var roll := rng.randf()
		cost[i] = 50 if roll < 0.1 else (rng.randi_range(150, 800) if roll < 0.3 else 100)
	var grid: Resource = load(GRID_RESOURCE).new()
	assert_str(grid.set_cells(width, height, 1.0, 8, Vector2.ZERO, cost, elevation, blocked)).is_empty()
	return grid


func _backend(grid: Resource, implementation: int, policy: int, algorithm: int = 0) -> Node:
	var backend: Node = load(GRID_BACKEND).new()
	backend.set("Grid", grid)
	backend.set("Implementation", implementation)
	backend.set("Algorithm", algorithm)
	add_child(backend)
	_nodes.append(backend)
	var profile := NavigationProfile.new()
	profile.dimension = SpatialDimension.DIM_2D
	profile.diagonal_policy = policy
	profile.max_path_points = 100000
	assert_bool(backend.prepare(profile, RID())).is_true()
	return backend


func test_managed_is_always_available_and_auto_follows_the_extension() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var grid := _random_grid(rng, 8, 8)
	assert_str(_backend(grid, MANAGED, 1).get_implementation()).is_equal("managed")
	var expected := "native" if ClassDB.class_exists(&"CohorsGridPathfinder") else "managed"
	assert_str(_backend(grid, AUTO, 1).get_implementation()).is_equal(expected)


func test_native_and_managed_agree_on_120_generated_grids() -> void:
	if not _native_available():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261214
	var compared := 0
	var identical_paths := 0
	for trial in 120:
		var policy := trial % 3
		var algorithm := (trial / 3) % 2
		var grid := _random_grid(rng, rng.randi_range(8, 48), rng.randi_range(8, 48))
		var managed := _backend(grid, MANAGED, policy, algorithm)
		var native := _backend(grid, NATIVE, policy, algorithm)
		var width: int = grid.width_cells()
		var height: int = grid.height_cells()
		for q in 5:
			var from := Vector2(rng.randi_range(0, width - 1) + 0.5, rng.randi_range(0, height - 1) + 0.5)
			var to := Vector2(rng.randi_range(0, width - 1) + 0.5, rng.randi_range(0, height - 1) + 0.5)
			var managed_path: PackedVector2Array = managed.find_path(from, to)
			var native_path: PackedVector2Array = native.find_path(from, to)
			var m: Dictionary = managed.get_last_query()
			var n: Dictionary = native.get_last_query()
			assert_str(n["status"]).override_failure_message("trial %d query %d status" % [trial, q]).is_equal(m["status"])
			assert_int(n["cost"]).override_failure_message("trial %d query %d cost" % [trial, q]).is_equal(m["cost"])
			assert_bool(native_path.is_empty()).is_equal(managed_path.is_empty())
			if not managed_path.is_empty():
				assert_vector(native_path[0]).is_equal(managed_path[0])
				assert_vector(native_path[native_path.size() - 1]).is_equal(managed_path[managed_path.size() - 1])
				if native_path == managed_path:
					identical_paths += 1
				compared += 1
		managed.free()
		native.free()
	assert_int(compared).is_greater(200)
	# Same costs, order, and tie keys: the paths are expected to be identical, not just equal-cost.
	assert_int(identical_paths).is_equal(compared)


func test_native_batch_matches_single_managed_queries() -> void:
	if not _native_available():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var grid := _random_grid(rng, 40, 40)
	var managed := _backend(grid, MANAGED, 1)
	var native := _backend(grid, NATIVE, 1)
	var queries: Array = []
	for i in 32:
		queries.append([Vector2(rng.randi_range(0, 39) + 0.5, rng.randi_range(0, 39) + 0.5),
			Vector2(rng.randi_range(0, 39) + 0.5, rng.randi_range(0, 39) + 0.5)])
	queries.append([Vector3.ZERO, Vector2.ONE])
	var batch: Array = native.find_paths(queries)
	assert_int(batch.size()).is_equal(queries.size())
	for i in queries.size():
		assert_array(batch[i]).is_equal(managed.find_path(queries[i][0], queries[i][1]))


func _cell_centres(width: int, height: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for y in height:
		for x in width:
			out.append(Vector2(x + 0.5, y + 0.5))
	return out


func test_native_flow_directions_match_managed_on_60_generated_grids() -> void:
	if not _native_available():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for trial in 60:
		var grid := _random_grid(rng, rng.randi_range(8, 40), rng.randi_range(8, 40))
		var width: int = grid.width_cells()
		var height: int = grid.height_cells()
		var managed := _backend(grid, MANAGED, trial % 3)
		var native := _backend(grid, NATIVE, trial % 3)
		var goal := Vector2(rng.randi_range(0, width - 1) + 0.5, rng.randi_range(0, height - 1) + 0.5)
		var cells := _cell_centres(width, height)
		var expected: PackedVector2Array = managed.get_flow_directions(goal, cells)
		var actual: PackedVector2Array = native.get_flow_directions(goal, cells)
		assert_int(actual.size()).is_equal(cells.size())
		for i in cells.size():
			# Tolerance: both normalise the same integer step in float; allow 1e-6 per component.
			if not actual[i].is_equal_approx(expected[i]):
				fail("trial %d cell %s: native %s, managed %s" % [trial, cells[i], actual[i], expected[i]])
				return
		managed.free()
		native.free()


func test_native_flow_field_is_cached_and_a_blocked_chunk_invalidates_it() -> void:
	if not _native_available():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var grid := _random_grid(rng, 32, 32)
	var runtime: Node = load("res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs").new()
	runtime.set("Grid", grid)
	add_child(runtime)
	_nodes.append(runtime)
	var native := _backend(grid, NATIVE, 1)
	native.set("Runtime", runtime)
	runtime.set_cells_blocked(Rect2i(14, 14, 4, 4), false)
	var goal := Vector2(15.5, 15.5)
	var positions := _cell_centres(32, 32)
	native.get_flow_directions(goal, positions)
	native.get_flow_directions(goal, positions)
	var stats: Dictionary = native.get_flow_cache_stats()
	assert_int(stats["misses"]).is_equal(1)
	assert_int(stats["hits"]).is_equal(1)
	# A blocked cell next to the goal changes a contributing chunk.
	runtime.set_cells_blocked(Rect2i(16, 15, 1, 1), true)
	native.get_flow_directions(goal, positions)
	stats = native.get_flow_cache_stats()
	assert_int(stats["invalidations"]).is_equal(1)
	assert_int(stats["misses"]).is_equal(2)
	assert_int(stats["bytes"]).is_less_equal(stats["max_bytes"])


func test_a_1000_unit_group_samples_one_native_field_in_one_call() -> void:
	if not _native_available():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var grid := _random_grid(rng, 64, 64)
	var native := _backend(grid, NATIVE, 1)
	var positions := PackedVector2Array()
	for i in 1000:
		positions.append(Vector2(rng.randf_range(0, 64), rng.randf_range(0, 64)))
	var directions: Variant = native.get_flow_directions(Vector2(32.5, 32.5), positions)
	assert_int(typeof(directions)).is_equal(TYPE_PACKED_VECTOR2_ARRAY)
	assert_int((directions as PackedVector2Array).size()).is_equal(1000)
	assert_int(native.get_flow_cache_stats()["entries"]).is_less_equal(1)


func test_native_benchmark_scenarios_conform() -> void:
	if not _native_available():
		return
	for path in ["res://benchmarks/scenarios/grid_pathfinding_backends.gd", "res://benchmarks/scenarios/flow_field_backends.gd"]:
		var scenario: Object = load(path).new()
		assert_array(BenchmarkScenarioContract.missing_methods(scenario)).is_empty()
		var root := Node.new()
		add_child(root)
		_nodes.append(root)
		assert_str(scenario.setup(root, 2)).is_empty()
		assert_str(scenario.tick()).is_empty()
		assert_bool(scenario.get_system_timings().is_empty()).is_false()
		scenario.teardown()
