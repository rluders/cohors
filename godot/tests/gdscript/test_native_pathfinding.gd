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
