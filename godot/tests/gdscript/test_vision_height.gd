extends GdUnitTestSuite
## M8-07: opt-in height-aware line of sight through the VisionManager, plus the ray debug overlay.

const MANAGER_SCENE := "res://addons/cohors/features/vision/vision_manager.tscn"
const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const NAV_RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"
const GEOMETRY_RESOURCE := "res://addons/cohors/dotnet/Environment/EnvironmentGeometryResource.cs"
const GEOMETRY_RUNTIME := "res://addons/cohors/dotnet/Environment/EnvironmentGeometryRuntime.cs"

class Unit extends BaseEntity:
	pass

## A unit with its own eye offset in its vision data (#352).
class TallUnit extends BaseEntity:
	var vision_eye_offset := 30.0

var registry: EntityRegistry
var manager: VisionManager
var nav: Node
var environment: Node


func before_test() -> void:
	registry = EntityRegistry.new()
	add_child(registry)
	manager = load(MANAGER_SCENE).instantiate()
	manager.fog_size = Vector2i(40, 40)
	add_child(manager)


func after_test() -> void:
	manager.free()
	if environment != null:
		environment.free()
	if nav != null:
		nav.free()
	registry.free()


func _unit(team: int, at: Vector3, sight: int = 20) -> Unit:
	var unit := Unit.new()
	unit.team = team
	unit.sight_range = sight
	unit.position = at
	add_child(unit)
	return unit


## Publishes a 40x40 geometry (cells of 1 unit from the origin) with a wall of occluders at x = 10 whose
## top is `height`, through the shared EnvironmentGeometryRuntime, and hands it to the manager.
func _ridge(height: float) -> void:
	var grid: Resource = load(GRID_RESOURCE).new()
	var cost := PackedInt32Array()
	cost.resize(40 * 40)
	cost.fill(100)
	var elevation := PackedFloat32Array()
	elevation.resize(40 * 40)
	var blocked := PackedByteArray()
	blocked.resize(40 * 40)
	assert_str(grid.set_cells(40, 40, 1.0, 8, Vector2.ZERO, cost, elevation, blocked)).is_empty()
	nav = load(NAV_RUNTIME).new()
	nav.set("Grid", grid)
	add_child(nav)
	var occlusion := PackedInt32Array()
	occlusion.resize(40 * 40)
	var top := PackedFloat32Array()
	top.resize(40 * 40)
	top.fill(NAN)
	var tags := PackedInt32Array()
	tags.resize(40 * 40)
	for y in 40:
		occlusion[y * 40 + 10] = 2
		top[y * 40 + 10] = height
	var companion: Resource = load(GEOMETRY_RESOURCE).new()
	assert_str(companion.set_cells(40, 40, 8, occlusion, top, tags)).is_empty()
	environment = load(GEOMETRY_RUNTIME).new()
	environment.set("Navigation", nav)
	environment.set("Geometry", companion)
	add_child(environment)
	assert_int(environment.commit()).is_greater(0)
	manager.environment = environment


func test_flat_policy_ignores_a_ridge() -> void:
	_ridge(8.0)
	var viewer := _unit(0, Vector3(5.5, 0, 12.5))
	var enemy := _unit(1, Vector3(15.5, 0, 12.5))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	viewer.free()
	enemy.free()


func test_height_aware_without_an_environment_stays_flat() -> void:
	manager.height_aware = true
	var viewer := _unit(0, Vector3(5.5, 0, 12.5))
	var enemy := _unit(1, Vector3(15.5, 0, 12.5))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	viewer.free()
	enemy.free()


# --- #421: say when height-aware vision has no height data; heights for blocked cells -------------------------

func _wall(x: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for y in 40:
		cells.append(Vector2i(x, y))
	return cells


func test_height_aware_without_height_data_warns_once() -> void:
	manager.height_aware = true
	manager.set_blocked_cells(_wall(10)) # blocked, but no height: still no height data
	for i in 3:
		manager.step_backend()
	assert_int(manager._height_data_warnings).is_equal(1)
	assert_bool(manager.get_vision_grid().is_height_aware()).is_false()


func test_no_height_data_warning_when_flat_or_given_heights() -> void:
	manager.step_backend() # height_aware off
	assert_int(manager._height_data_warnings).is_equal(0)
	manager.height_aware = true
	manager.set_blocked_cells(_wall(10), true, 4.0)
	manager.step_backend()
	assert_int(manager._height_data_warnings).is_equal(0)


func test_no_height_data_warning_with_an_environment() -> void:
	manager.height_aware = true
	_ridge(8.0)
	manager.step_backend()
	assert_int(manager._height_data_warnings).is_equal(0)


func test_editor_warning_when_height_aware_has_no_environment() -> void:
	var warnings := manager._get_configuration_warnings()
	assert_str(" ".join(warnings)).not_contains("environment")
	manager.height_aware = true
	assert_str(" ".join(manager._get_configuration_warnings())).contains("environment").contains("top_height")
	_ridge(8.0)
	assert_str(" ".join(manager._get_configuration_warnings())).not_contains("height_aware")


func test_blocked_cells_with_a_height_hide_from_the_ground_and_not_from_above() -> void:
	manager.height_aware = true
	assert_int(manager.set_blocked_cells(_wall(10), true, 4.0)).is_equal(40)
	var tank := _unit(0, Vector3(5.5, 0, 12.5))
	var aircraft := _unit(1, Vector3(5.5, 20, 13.5))
	var boat := _unit(2, Vector3(15.5, 0, 12.5))
	manager.team_count = 3
	manager.resize(Vector2(40, 40)) # three teams; the walls and their height survive the reconfigure
	manager.step_backend()
	var grid: RefCounted = manager.get_vision_grid()
	assert_bool(grid.is_height_aware()).is_true()
	assert_bool(grid.is_entity_visible(0, boat.entity_id)).override_failure_message("the tank saw through the 4 m wall").is_false()
	assert_bool(grid.is_entity_visible(1, boat.entity_id)).override_failure_message("the aircraft did not see over the wall").is_true()
	assert_int(manager._height_data_warnings).is_equal(0)
	tank.free()
	aircraft.free()
	boat.free()


func test_blocked_cells_without_a_height_use_the_default_blocker_height() -> void:
	manager.height_aware = true
	manager.set_blocked_cells([Vector2i(39, 39)] as Array[Vector2i], true, 4.0) # height data elsewhere
	manager.set_blocked_cells(_wall(10)) # no height: default_blocker_height (2 m)
	var viewer := _unit(0, Vector3(5.5, 0, 12.5))
	var enemy := _unit(1, Vector3(15.5, 0, 12.5))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false() # the ray crosses the wall at 0.8 < 2
	manager.viewer_eye_height = 5.0 # crosses it at 2.5
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	viewer.free()
	enemy.free()


func test_the_environment_wins_over_blocked_cell_heights() -> void:
	manager.height_aware = true
	manager.set_blocked_cells(_wall(10), true, 0.5) # low enough for the eye at 1.6 to look over
	_ridge(8.0)
	var viewer := _unit(0, Vector3(5.5, 0, 12.5))
	var enemy := _unit(1, Vector3(15.5, 0, 12.5))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	# Without the environment the blocked cells' own height applies again.
	manager.environment = null
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	viewer.free()
	enemy.free()


func test_clearing_the_cells_drops_their_height() -> void:
	manager.height_aware = true
	manager.set_blocked_cells(_wall(10), true, 4.0)
	manager.set_blocked_cells(_wall(10), false)
	assert_bool(manager.get_vision_grid().is_height_aware()).is_false()
	manager.step_backend()
	assert_int(manager._height_data_warnings).is_equal(1)


func test_ridge_hides_an_enemy_from_a_low_viewer_and_a_hill_reveals_it() -> void:
	manager.height_aware = true
	_ridge(8.0)
	var viewer := _unit(0, Vector3(5.5, 0, 12.5))
	var enemy := _unit(1, Vector3(15.5, 0, 12.5))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	assert_int(manager.get_fog_image().get_pixel(15, 12).r8).is_equal(0)
	assert_int(manager.get_fog_image().get_pixel(6, 12).r8).is_equal(255)
	# A viewer whose eye is above the ridge top looks over it.
	manager.viewer_eye_height = 20.0
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	assert_int(manager.get_fog_image().get_pixel(15, 12).r8).is_equal(255)
	viewer.free()
	enemy.free()


func test_trace_ray_names_the_blocking_cell_and_overlay_draws_it() -> void:
	manager.height_aware = true
	_ridge(8.0)
	var trace := manager.trace_ray(Vector2i(5, 12), 1.6, Vector2i(15, 12))
	assert_bool(trace["visible"]).is_false()
	assert_vector(Vector2(trace["first_blocker"])).is_equal(Vector2(10, 12))
	var overlay: VisionRayDebug3D = auto_free(VisionRayDebug3D.new())
	add_child(overlay)
	assert_int(overlay.show_trace(trace, Vector2i(5, 12), Vector2i(15, 12))).is_equal(trace["samples"].size())
	assert_int(overlay.get_child_count()).is_equal(1)
	overlay.clear()


# --- #352: per-viewer height and target height -------------------------------------------------------------

func test_aircraft_sees_over_the_ridge_and_tank_does_not() -> void:
	manager.height_aware = true
	_ridge(8.0)
	var tank := _unit(0, Vector3(5.5, 0, 12.5))
	var aircraft := _unit(1, Vector3(5.5, 20, 13.5))
	var boat := _unit(2, Vector3(15.5, 0, 12.5))
	manager.team_count = 3
	manager.resize(Vector2(40, 40)) # three teams
	manager.step_backend()
	var grid: RefCounted = manager.get_vision_grid()
	assert_bool(grid.is_entity_visible(0, boat.entity_id)).override_failure_message("the tank saw through the ridge").is_false()
	assert_bool(grid.is_entity_visible(1, boat.entity_id)).override_failure_message("the aircraft did not see over the ridge").is_true()
	assert_bool(grid.is_visible(1, Vector2i(11, 13))).is_false() # the ground right behind the ridge stays hidden
	tank.free()
	aircraft.free()
	boat.free()


func test_aircraft_behind_the_ridge_is_visible_from_altitude() -> void:
	manager.height_aware = true
	_ridge(8.0)
	var viewer := _unit(0, Vector3(5.5, 0, 12.5))
	var aircraft := _unit(1, Vector3(15.5, 20, 12.5))
	var tank := _unit(1, Vector3(15.5, 0, 14.5))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(aircraft.entity_id)).is_true()
	assert_bool(aircraft.visible).is_true()
	assert_bool(manager.is_entity_visible(tank.entity_id)).is_false()
	assert_int(manager.get_fog_image().get_pixel(15, 12).r8).is_equal(0) # the aircraft is seen, not its ground
	# It lands behind the ridge: hidden again.
	aircraft.position.y = 0.0
	manager.step_backend()
	assert_bool(manager.is_entity_visible(aircraft.entity_id)).is_false()
	viewer.free()
	aircraft.free()
	tank.free()


func test_per_unit_eye_offset_overrides_the_default() -> void:
	manager.height_aware = true
	_ridge(8.0)
	var tall := TallUnit.new()
	tall.team = 0
	tall.sight_range = 20
	tall.position = Vector3(5.5, 0, 12.5)
	add_child(tall)
	var enemy := _unit(1, Vector3(15.5, 0, 12.5))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	tall.free()
	enemy.free()


func test_flat_policy_ignores_unit_heights() -> void:
	var walls: Array[Vector2i] = []
	for y in 40:
		walls.append(Vector2i(10, y))
	manager.set_blocked_cells(walls)
	var aircraft := _unit(0, Vector3(5.5, 50, 12.5))
	var high_enemy := _unit(1, Vector3(15.5, 50, 12.5))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(high_enemy.entity_id)).is_false() # the wall hides it, heights or not
	assert_int(manager.get_fog_image().get_pixel(15, 12).r8).is_equal(0)
	aircraft.free()
	high_enemy.free()


func _simulation_viewer(domain: StringName, altitude: float) -> SimulationFacade:
	var sim := SimulationFacade.new()
	add_child(sim)
	assert_bool(sim.prepare(MovementProfile.new())).is_true()
	assert_int(sim.create_units(PackedVector2Array([Vector2(5.5, 12.5)]), domain, altitude).size()).is_equal(1)
	sim.step_once()
	manager.simulation = sim
	manager.simulation_team = 0
	manager.simulation_sight_range = 20.0
	return sim


func test_simulation_aircraft_sees_over_the_ridge_from_its_snapshot_height() -> void:
	manager.height_aware = true
	_ridge(8.0)
	var sim := _simulation_viewer(&"air", 20.0)
	assert_float(sim.get_snapshot().get_heights()[0]).is_equal(20.0)
	var enemy := _unit(1, Vector3(15.5, 0, 12.5))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	manager.simulation = null
	sim.free()
	enemy.free()


func test_simulation_ground_unit_does_not_see_over_the_ridge() -> void:
	manager.height_aware = true
	_ridge(8.0)
	var sim := _simulation_viewer(MovementDomain.GROUND, 0.0)
	var enemy := _unit(1, Vector3(15.5, 0, 12.5))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	manager.simulation = null
	sim.free()
	enemy.free()


# --- #446: timed reveals look over heights unless they respect line of sight ------------------------------------

func test_a_reveal_shows_an_entity_behind_a_ridge() -> void:
	manager.auto_step = false
	manager.height_aware = true
	_ridge(8.0)
	var viewer := _unit(0, Vector3(5.5, 0, 12.5))
	var enemy := _unit(1, Vector3(15.5, 0, 12.5), 0)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	var mark := manager.reveal_entity(0, enemy.entity_id, 0.0, 8)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).override_failure_message("the mark did not show the enemy behind the ridge").is_true()
	manager.cancel_reveal(mark)
	# An area reveal on the viewer's side sees over the ridge by default, and not when it respects line of sight.
	var scan := manager.reveal_area(0, Vector3(5.5, 0, 12.5), 12.0, 8, true)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	assert_int(manager.get_fog_image().get_pixel(15, 12).r8).is_equal(0) # the mark showed the entity, not its cell
	manager.cancel_reveal(scan)
	manager.reveal_area(0, Vector3(5.5, 0, 12.5), 12.0, 8)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	assert_int(manager.get_fog_image().get_pixel(15, 12).r8).is_equal(255)
	viewer.free()
	enemy.free()
