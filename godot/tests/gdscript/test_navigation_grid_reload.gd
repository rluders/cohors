extends GdUnitTestSuite
## #398: a NavigationGridResource loaded from a file stays usable when it is loaded again after its
## last user was freed. Godot cannot bring back the managed side of a cached C# resource once the .NET
## GC collected it, so the grid keeps loaded instances (one per resource path); see the class remarks.

const GRID_SCRIPT := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const RELOAD_CHECK := "res://tests/fixtures/navigation/grid_reload_check.gd"
## A map whose ground grid is a sub-resource, cached as "movement_map.tres::<id>".
const MAP := "res://demo/movement/movement_map.tres"
const GRID_FILE := "user://test_navigation_grid_reload.tres"


func after_test() -> void:
	if FileAccess.file_exists(GRID_FILE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(GRID_FILE))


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


## Runs the reload loop in its own process: without the fix it aborts there, not in this test run.
func _reload_exit_code(path: String) -> int:
	var output: Array = []
	var code := OS.execute(OS.get_executable_path(),
		["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", RELOAD_CHECK, "--", path], output, true)
	if code != 0:
		print("\n".join(PackedStringArray(output)).right(2000))
	return code


## #497: on GitHub's runners the reload child process aborts at shutdown, after many "Leaked unsafe
## reference" errors, in about half of the runs; it passes locally. Until #497 is fixed, the two child-process
## checks are skipped there (set COHORS_RUN_GRID_RELOAD_CHECK=1 to run them anyway). The in-process tests
## below still run everywhere.
func _quarantined_on_ci() -> bool:
	if OS.has_environment("GITHUB_ACTIONS") and not OS.has_environment("COHORS_RUN_GRID_RELOAD_CHECK"):
		print("test_navigation_grid_reload: child-process check skipped on CI until #497 is fixed")
		return true
	return false


func test_a_map_grid_survives_being_loaded_again_while_the_gc_runs() -> void:
	if _quarantined_on_ci():
		return
	assert_int(_reload_exit_code(MAP)).is_equal(0)


func test_a_grid_file_survives_being_loaded_again_while_the_gc_runs() -> void:
	if _quarantined_on_ci():
		return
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


func test_a_newer_load_of_the_same_path_replaces_the_kept_grid() -> void:
	assert_int(ResourceSaver.save(_new_grid(), GRID_FILE)).is_equal(OK)
	var first: Resource = ResourceLoader.load(GRID_FILE, "", ResourceLoader.CACHE_MODE_IGNORE)
	await get_tree().process_frame
	assert_bool(first.is_kept_loaded()).is_true()
	var second: Resource = ResourceLoader.load(GRID_FILE, "", ResourceLoader.CACHE_MODE_IGNORE)
	await get_tree().process_frame
	assert_bool(second.is_kept_loaded()).is_true()
	assert_bool(first.is_kept_loaded()).is_false()
