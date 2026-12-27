extends GdUnitTestSuite
## #398: a NavigationGridResource loaded from a file stays usable when it is loaded again after its
## last user was freed. Godot cannot bring back the managed side of a cached C# resource once the .NET
## GC collected it (#497), so the grid keeps the instances Godot's resource cache holds; see the class
## remarks. Without the kept grids the child-process checks abort; tools/repro/csharp-cached-resource.gd
## is the longer reproduction.

const GRID_SCRIPT := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const RELOAD_CHECK := "res://tests/fixtures/navigation/grid_reload_check.gd"
## A map whose ground grid is a sub-resource, cached as "movement_map.tres::<id>".
const MAP := "res://demo/movement/movement_map.tres"
const GRID_FILE := "user://test_navigation_grid_reload.tres"
const OTHER_GRID_FILE := "user://test_navigation_grid_reload_other.tres"


func after_test() -> void:
	for file in [GRID_FILE, OTHER_GRID_FILE]:
		if FileAccess.file_exists(file):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(file))


func _new_grid() -> Resource:
	var cost := PackedInt32Array()
	cost.resize(4)
	cost.fill(100)
	var elevation := PackedFloat32Array()
	elevation.resize(4)
	var blocked := PackedByteArray()
	blocked.resize(4)
	var grid: Resource = load(GRID_SCRIPT).new()
	assert_str(grid.set_cells(2, 2, 1.0, 8, Vector2.ZERO, cost, elevation, blocked)).is_empty()
	return grid


## Runs the reload loop in its own process: without the fix it aborts there, not in this test run. On a
## failure it prints the child's summary and its first errors, which name the cause; the end of the
## output is mostly the backtrace.
func _reload_exit_code(path: String) -> int:
	var output: Array = []
	var code := OS.execute(OS.get_executable_path(),
		["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", RELOAD_CHECK, "--", path], output, true)
	if code != 0:
		var lines := "\n".join(PackedStringArray(output)).split("\n")
		var shown := PackedStringArray()
		var errors := 0
		for line in lines:
			if line.begins_with("grid_reload_check:"):
				shown.append(line)
			elif (line.contains("FATAL") or line.begins_with("ERROR:")) and errors < 10:
				shown.append(line)
				errors += 1
		print("grid_reload_check exited with %d:\n%s" % [code, "\n".join(shown)])
	return code


func test_a_map_grid_survives_being_loaded_again_while_the_gc_runs() -> void:
	assert_int(_reload_exit_code(MAP)).is_equal(0)


func test_a_grid_file_survives_being_loaded_again_while_the_gc_runs() -> void:
	assert_int(ResourceSaver.save(_new_grid(), GRID_FILE)).is_equal(OK)
	assert_int(_reload_exit_code(GRID_FILE)).is_equal(0)


func test_loaded_grids_are_kept_and_grids_built_in_code_are_not() -> void:
	var map := load(MAP) as MapDefinition
	var sub_grid: Resource = map.navigation_grids[MovementDomain.GROUND]
	assert_int(ResourceSaver.save(_new_grid(), GRID_FILE)).is_equal(OK)
	var file_grid: Resource = load(GRID_FILE)
	var built := _new_grid()
	await get_tree().process_frame
	assert_bool(sub_grid.is_kept_loaded()).is_true()
	assert_bool(file_grid.is_kept_loaded()).is_true()
	assert_bool(built.is_kept_loaded()).is_false()


func test_a_grid_replaced_in_the_cache_is_released_at_the_next_load() -> void:
	assert_int(ResourceSaver.save(_new_grid(), GRID_FILE)).is_equal(OK)
	var first: Resource = load(GRID_FILE)
	await get_tree().process_frame
	assert_bool(first.is_kept_loaded()).is_true()
	_new_grid().take_over_path(GRID_FILE)
	assert_object(ResourceLoader.get_cached_ref(GRID_FILE)).is_not_same(first)
	assert_int(ResourceSaver.save(_new_grid(), OTHER_GRID_FILE)).is_equal(OK)
	var other: Resource = load(OTHER_GRID_FILE)
	await get_tree().process_frame
	assert_bool(other.is_kept_loaded()).is_true()
	assert_bool(first.is_kept_loaded()).is_false()


func test_a_grid_loaded_past_the_cache_is_not_kept() -> void:
	assert_int(ResourceSaver.save(_new_grid(), GRID_FILE)).is_equal(OK)
	var uncached: Resource = ResourceLoader.load(GRID_FILE, "", ResourceLoader.CACHE_MODE_IGNORE)
	await get_tree().process_frame
	assert_bool(uncached.has_grid()).is_true()
	assert_bool(uncached.is_kept_loaded()).is_false()
