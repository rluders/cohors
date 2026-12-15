extends GdUnitTestSuite
## M2-05: NavigationGridRuntime, the GDScript-facing runtime obstacle node.

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"

var _runtime: Node
var _events: Array = []


func before_test() -> void:
	# 32x32 cells of 2 units, chunks of 8, origin (-32, -32); cell (0, 0) has baked cost 250.
	var grid: Resource = load(GRID_RESOURCE).new()
	var cost := PackedInt32Array()
	cost.resize(32 * 32)
	cost.fill(100)
	cost[0] = 250
	var elevation := PackedFloat32Array()
	elevation.resize(32 * 32)
	var blocked := PackedByteArray()
	blocked.resize(32 * 32)
	assert_str(grid.set_cells(32, 32, 2.0, 8, Vector2(-32, -32), cost, elevation, blocked)).is_empty()
	_runtime = load(RUNTIME).new()
	_runtime.set("Grid", grid)
	add_child(_runtime)
	_events = []
	_runtime.connect("chunks_changed", func(chunks: Array, revision: int) -> void: _events.append([chunks, revision]))


func after_test() -> void:
	_runtime.free()


func test_a_temporary_wall_invalidates_exactly_the_chunks_it_touches() -> void:
	# A wall along x in [-2, 2] crosses the chunk edge at x = 0 (cell 16 starts chunk 2).
	var changed: int = _runtime.set_area_blocked(Rect2(-2, -10, 4, 4), true)
	assert_int(changed).is_equal(2)
	assert_int(_events.size()).is_equal(1)
	assert_array(_events[0][0]).contains_exactly_in_any_order([Vector2i(1, 1), Vector2i(2, 1)])
	assert_int(_events[0][1]).is_equal(_runtime.get_revision())
	assert_bool(_runtime.is_blocked(_runtime.world_to_cell(Vector2(1, -9)))).is_true()
	assert_int(_runtime.get_chunk_revision(Vector2i(1, 1))).is_equal(1)
	assert_int(_runtime.get_chunk_revision(Vector2i(0, 0))).is_equal(0)


func test_identical_update_emits_nothing() -> void:
	_runtime.set_circle_blocked(Vector2(5, 5), 3.0, true)
	var revision: int = _runtime.get_revision()
	assert_int(_runtime.set_circle_blocked(Vector2(5, 5), 3.0, true)).is_equal(0)
	assert_int(_events.size()).is_equal(1)
	assert_int(_runtime.get_revision()).is_equal(revision)


func test_clear_restores_baked_cost_and_walkability() -> void:
	_runtime.set_cells_blocked(Rect2i(0, 0, 2, 2), true)
	assert_bool(_runtime.is_blocked(Vector2i(0, 0))).is_true()
	_runtime.clear_cells(Rect2i(0, 0, 2, 2))
	assert_bool(_runtime.is_blocked(Vector2i(0, 0))).is_false()
	assert_int(_runtime.cost_at(Vector2i(0, 0))).is_equal(250)
	assert_int(_events.size()).is_equal(2)


func test_batch_emits_once_and_matches_single_calls() -> void:
	var changed: int = _runtime.apply_updates([
		{"rect": Rect2(-30, -30, 10, 10)},
		{"center": Vector2(10, 10), "radius": 5.0},
		{"cells": Rect2i(30, 0, 2, 32), "blocked": true},
		{"cells": Rect2i(30, 4, 2, 2), "clear": true},
	])
	assert_int(_events.size()).is_equal(1)
	assert_int(changed).is_equal(_events[0][0].size())
	var batch_state := _state()
	_runtime.reset()
	_runtime.set_area_blocked(Rect2(-30, -30, 10, 10), true)
	_runtime.set_circle_blocked(Vector2(10, 10), 5.0, true)
	_runtime.set_cells_blocked(Rect2i(30, 0, 2, 32), true)
	_runtime.clear_cells(Rect2i(30, 4, 2, 2))
	assert_array(_state()).is_equal(batch_state)


func test_batch_with_a_malformed_entry_applies_nothing() -> void:
	var changed: int = _runtime.apply_updates([{"rect": Rect2(0, 0, 4, 4)}, {"blocked": true}])
	assert_int(changed).is_equal(0)
	assert_int(_runtime.get_revision()).is_equal(0)
	assert_bool(_runtime.is_blocked(_runtime.world_to_cell(Vector2(1, 1)))).is_false()


func _state() -> Array:
	var out := []
	for y in 32:
		for x in 32:
			out.append(_runtime.is_blocked(Vector2i(x, y)))
	return out
