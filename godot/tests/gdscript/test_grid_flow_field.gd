extends GdUnitTestSuite
## M2-07: flow-field sampling through GridNavigationBackend: batch equals single, obstacles reroute,
## the cache is reused and invalidated by runtime obstacles.

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const GRID_BACKEND := "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"
const RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"
const SIZE := 24

var _runtime: Node
var _backend: Node


func before_test() -> void:
	# 24x24 cells of 1 unit, chunks of 8, origin (0, 0); a wall at x = 12 for y 0..17.
	var grid: Resource = load(GRID_RESOURCE).new()
	var cost := PackedInt32Array()
	cost.resize(SIZE * SIZE)
	cost.fill(100)
	var elevation := PackedFloat32Array()
	elevation.resize(SIZE * SIZE)
	var blocked := PackedByteArray()
	blocked.resize(SIZE * SIZE)
	for y in 18:
		blocked[y * SIZE + 12] = 1
	assert_str(grid.set_cells(SIZE, SIZE, 1.0, 8, Vector2.ZERO, cost, elevation, blocked)).is_empty()
	_runtime = load(RUNTIME).new()
	_runtime.set("Grid", grid)
	add_child(_runtime)
	_backend = load(GRID_BACKEND).new()
	_backend.set("Runtime", _runtime)
	add_child(_backend)
	var profile := NavigationProfile.new()
	profile.dimension = SpatialDimension.DIM_2D
	profile.diagonal_policy = NavigationProfile.DiagonalPolicy.NO_CORNER_CUTTING
	assert_bool(_backend.prepare(profile, RID())).is_true()


func after_test() -> void:
	_backend.free()
	_runtime.free()


func _positions() -> PackedVector2Array:
	var out := PackedVector2Array()
	for y in range(0, SIZE, 3):
		for x in range(0, SIZE, 2):
			out.append(Vector2(x + 0.5, y + 0.5))
	return out


func test_batch_sampling_matches_single_sampling() -> void:
	var goal := Vector2(20.5, 4.5)
	var positions := _positions()
	var batch: PackedVector2Array = _backend.get_flow_directions(goal, positions)
	assert_int(batch.size()).is_equal(positions.size())
	for i in positions.size():
		assert_vector(batch[i]).is_equal(_backend.get_flow_direction(goal, positions[i]))
	# One field served all of it.
	var stats: Dictionary = _backend.get_flow_cache_stats()
	assert_int(stats["misses"]).is_equal(1)
	assert_int(stats["entries"]).is_equal(1)
	assert_int(stats["hits"]).is_equal(positions.size())


func test_field_routes_units_around_the_wall() -> void:
	var goal := Vector2(20.5, 4.5)
	var position := Vector2(4.5, 4.5)
	for step in 200:
		if position.distance_to(goal) < 0.01:
			break
		var direction: Vector2 = _backend.get_flow_direction(goal, position)
		assert_bool(direction.is_zero_approx()).override_failure_message("stalled at %s" % position).is_false()
		position += Vector2(signf(direction.x), signf(direction.y))
		assert_bool(_runtime.is_blocked(_runtime.world_to_cell(position))).is_false()
	assert_vector(position).is_equal(goal)
	assert_vector(_backend.get_flow_direction(goal, goal)).is_equal(Vector2.ZERO)


func test_runtime_obstacle_in_a_dependency_chunk_invalidates_the_field() -> void:
	var goal := Vector2(20.5, 4.5)
	var before: Vector2 = _backend.get_flow_direction(goal, Vector2(4.5, 20.5))
	# Close the gap under the wall: the left side can no longer reach the goal.
	_runtime.set_area_blocked(Rect2(12, 18, 1, 6), true)
	var after: Vector2 = _backend.get_flow_direction(goal, Vector2(4.5, 20.5))
	assert_bool(before.is_zero_approx()).is_false()
	assert_vector(after).is_equal(Vector2.ZERO)
	var stats: Dictionary = _backend.get_flow_cache_stats()
	assert_int(stats["invalidations"]).is_equal(1)
	assert_int(stats["misses"]).is_equal(2)
