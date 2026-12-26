extends GdUnitTestSuite
## #404: MapDefinition (player slots, starts, team presets, resource spawns), the StartPosition2D/3D and
## ResourceSpawn2D/3D markers, the validation through CohorsValidation and validate_project.gd (starts on
## the grid, reachability per movement domain, nearest resources, scene markers), and the preview bake.

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const VALIDATE_PROJECT := "res://addons/cohors/editor/validate_project.gd"
const DEMO_MAPS: Array[String] = ["res://demo/movement/movement_map.tres", "res://demo/domains/domains_map.tres"]
const WIDTH := 20
const HEIGHT := 10
## The walls of the enclosed start: a closed ring of cells around (15, 5).
const BOX := Rect2i(13, 3, 5, 5)

var _scratch: Array[String] = []


func after_test() -> void:
	for path in _scratch:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_scratch.clear()


## A WIDTH x HEIGHT grid of 1-unit cells at the origin, blocked where `blocked_at(cell)` is true.
func _grid(blocked_at: Callable = func(_cell: Vector2i) -> bool: return false) -> Resource:
	var cost := PackedInt32Array()
	cost.resize(WIDTH * HEIGHT)
	cost.fill(100)
	var elevation := PackedFloat32Array()
	elevation.resize(WIDTH * HEIGHT)
	var blocked := PackedByteArray()
	blocked.resize(WIDTH * HEIGHT)
	for y in HEIGHT:
		for x in WIDTH:
			blocked[y * WIDTH + x] = 1 if blocked_at.call(Vector2i(x, y)) else 0
	var grid: Resource = load(GRID_RESOURCE).new()
	assert_str(grid.set_cells(WIDTH, HEIGHT, 1.0, 8, Vector2.ZERO, cost, elevation, blocked)).is_empty()
	return grid


func _ring(cell: Vector2i) -> bool:
	var inner := BOX.grow(-1)
	return BOX.has_point(cell) and not inner.has_point(cell)


func _slot(at: Vector2) -> MapPlayerSlot:
	var slot := MapPlayerSlot.new()
	slot.start_position = at
	return slot


## Two starts, west (2.5, 5.5) and east (15.5, 5.5), on an open ground grid, one gold spawn by each.
func _map(ground: Resource = null) -> MapDefinition:
	var map := MapDefinition.new()
	map.display_name = "Test map"
	map.size = Vector2(WIDTH, HEIGHT)
	map.navigation_grids = {MovementDomain.GROUND: ground if ground != null else _grid()}
	map.slots = [_slot(Vector2(2.5, 5.5)), _slot(Vector2(15.5, 5.5))]
	map.team_presets = {"1v1": PackedInt32Array([0, 1])}
	map.resource_spawns = [MapResourceSpawn.make(Vector2(4.5, 2.5), "gold"), MapResourceSpawn.make(Vector2(15.5, 4.5), "gold")]
	return map


## Colours equal to 8-bit precision (the images are RGBA8).
func _same_color(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.004 and absf(a.g - b.g) < 0.004 and absf(a.b - b.b) < 0.004 and absf(a.a - b.a) < 0.004


func _save(resource: Resource, path: String) -> String:
	assert_int(ResourceSaver.save(resource, path)).is_equal(OK)
	_scratch.append(path)
	return path


# --- Demo maps ----------------------------------------------------------------------------------

func test_the_demo_maps_are_valid() -> void:
	for path in DEMO_MAPS:
		var map := load(path) as MapDefinition
		assert_object(map).is_not_null()
		assert_bool(MapDefinition.can_check_grids()).is_true()
		assert_array(map.get_warnings()).is_empty()
		assert_array(CohorsValidation.validate_resource(map)).is_empty()
		assert_int(map.slots.size()).is_equal(2)
		assert_object(map.preview).is_not_null()


func test_the_demo_maps_describe_the_grids_the_demos_build() -> void:
	var movement: Node = auto_free((load("res://demo/movement/movement_2d.tscn") as PackedScene).instantiate())
	add_child(movement)
	var movement_grid: Resource = movement.get_children().filter(func(child: Node) -> bool: return child.get("Grid") != null)[0].get("Grid")
	var movement_map := load(DEMO_MAPS[0]) as MapDefinition
	assert_str(movement_map.get_grid().content_hash()).is_equal(movement_grid.content_hash())
	var domains: Node = auto_free((load("res://demo/domains/movement_domains_2d.tscn") as PackedScene).instantiate())
	add_child(domains)
	var domains_map := load(DEMO_MAPS[1]) as MapDefinition
	for domain: StringName in [&"ground", &"water", &"air"]:
		var live: Resource = domains.get_node("%sGrid" % String(domain).capitalize()).get("Grid")
		assert_str(domains_map.get_grid(domain).content_hash()).is_equal(live.content_hash())


# --- Reachability ---------------------------------------------------------------------------------

func test_an_open_map_is_valid() -> void:
	assert_array(_map().get_warnings()).is_empty()
	assert_bool(_map().is_valid()).is_true()


func test_an_enclosed_start_fails_naming_the_slots() -> void:
	var map := _map(_grid(_ring))
	assert_array(map.get_warnings()).contains_exactly(["slot 0 cannot reach slot 1 on the ground grid"])
	var results := CohorsValidation.validate_resource(map)
	assert_bool(CohorsValidation.has_errors(results)).is_true()
	assert_str(CohorsValidation.format(results[0])).contains("slot 0 cannot reach slot 1 on the ground grid")


func test_validate_project_fails_on_an_enclosed_start_and_passes_on_an_open_map() -> void:
	var godot := OS.get_executable_path()
	var project := ProjectSettings.globalize_path("res://")
	var enclosed := _save(_map(_grid(_ring)), "user://enclosed_map.tres")
	var output := []
	assert_int(OS.execute(godot, ["--headless", "--path", project, "--script", VALIDATE_PROJECT, "--", enclosed], output)).is_equal(1)
	assert_str("\n".join(output)).contains("error: [%s] slot 0 cannot reach slot 1 on the ground grid" % enclosed)
	var open := _save(_map(), "user://open_map.tres")
	assert_int(OS.execute(godot, ["--headless", "--path", project, "--script", VALIDATE_PROJECT, "--", open], [])).is_equal(0)


func test_a_start_on_a_blocked_cell_or_off_the_grid_is_named() -> void:
	var map := _map(_grid(func(cell: Vector2i) -> bool: return cell == Vector2i(2, 5)))
	map.slots.append(_slot(Vector2(30.0, 5.0)))
	map.team_presets.clear()
	assert_array(map.get_warnings()).contains_exactly([
		"slot 0 start (2.5, 5.5) is on a blocked cell (2, 5) of the ground grid",
		"slot 2 start (30.0, 5.0) is off the ground grid"])


func test_every_pair_of_separated_starts_is_named_once() -> void:
	# A wall at x = 8 splits the map; slot 2 sits west with slot 0.
	var map := _map(_grid(func(cell: Vector2i) -> bool: return cell.x == 8))
	map.slots.append(_slot(Vector2(5.5, 8.5)))
	map.team_presets.clear()
	assert_array(map.get_warnings()).contains_exactly([
		"slot 0 cannot reach slot 1 on the ground grid",
		"slot 1 cannot reach slot 2 on the ground grid"])


func test_the_nearest_resource_must_be_reachable() -> void:
	# Slot 0's nearest gold (4.5, 2.5) stands in a walled-in cell; a farther gold it can reach does not help.
	var map := _map(_grid(func(cell: Vector2i) -> bool: return Rect2i(3, 1, 3, 3).has_point(cell) and cell != Vector2i(4, 2)))
	map.resource_spawns.append(MapResourceSpawn.make(Vector2(9.5, 8.5), "gold"))
	map.resource_spawns.append(MapResourceSpawn.make(Vector2(7.5, 9.5), "wood"))
	assert_array(map.get_warnings()).contains_exactly([
		"slot 0 cannot reach its nearest gold (resource spawn 0 at (4.5, 2.5)) on the ground grid"])


func test_a_blocking_resource_node_is_reached_from_a_neighbour_within_its_radius() -> void:
	# A 3x3 gold mine footprint blocks its cells; the start reaches it from the cells around it.
	var map := _map(_grid(func(cell: Vector2i) -> bool: return Rect2i(3, 1, 3, 3).has_point(cell)))
	map.resource_spawns[0].radius = 1.5
	assert_array(map.get_warnings()).is_empty()
	map.resource_spawns[0].radius = 0.0
	assert_array(map.get_warnings()).contains_exactly([
		"slot 0 cannot reach its nearest gold (resource spawn 0 at (4.5, 2.5)) on the ground grid"])


func test_a_resource_spawn_off_the_grid_is_named() -> void:
	var map := _map()
	map.resource_spawns.append(MapResourceSpawn.make(Vector2(-3.0, 4.0), "wood"))
	assert_array(map.get_warnings()).contains_exactly(["resource spawn 2 (wood) at (-3.0, 4.0) is off the ground grid"])


func test_other_domains_check_the_starts_that_stand_in_them() -> void:
	var map := _map()
	# Air is open: both starts reach each other. Water covers only the east start, so nothing to pair.
	map.navigation_grids[&"air"] = _grid()
	map.navigation_grids[&"water"] = _grid(func(cell: Vector2i) -> bool: return cell.x < 12)
	assert_array(map.get_warnings()).is_empty()
	# Water now covers both starts but a sand bar at x = 8 splits it.
	map.navigation_grids[&"water"] = _grid(func(cell: Vector2i) -> bool: return cell.x == 8)
	assert_array(map.get_warnings()).contains_exactly(["slot 0 cannot reach slot 1 on the water grid"])


# --- Definition checks ------------------------------------------------------------------------------

func test_missing_or_unbaked_grids_are_named() -> void:
	var map := _map()
	map.navigation_grids = {&"water": load(GRID_RESOURCE).new()}
	assert_array(map.get_warnings()).contains_exactly([
		"the map has no ground navigation grid (navigation_grids[&\"ground\"])",
		"the water grid is not a baked NavigationGridResource"])


func test_definition_fields_are_checked() -> void:
	var catalog := Catalog.new()
	var worker := CatalogEntry.new()
	worker.id = &"worker"
	worker.scene = PackedScene.new()
	catalog.entries = [worker]
	var map := _map()
	map.display_name = " "
	map.size = Vector2(0, 10)
	map.catalog = catalog
	map.slots[0].starting_units = {&"worker": 0, &"dragon": 1}
	map.slots[1].starting_resources = {"gold": -5}
	map.team_presets["2v2"] = PackedInt32Array([0, 0, 1])
	map.team_presets["bad"] = PackedInt32Array([0, -1])
	map.resource_spawns.append(MapResourceSpawn.make(Vector2(9.5, 9.5), ""))
	map.resource_spawns.append(null)
	assert_array(map.get_warnings()).contains_exactly([
		"display_name is empty",
		"size must be greater than 0 (is (0.0, 10.0))",
		"slot 0 starts with 0 of 'worker' (must be at least 1)",
		"slot 0 starts with 'dragon', which is not in the catalog",
		"slot 1 starts with -5 gold (must not be negative)",
		"team preset '2v2' lists 3 teams for 2 slots",
		"team preset 'bad' has a negative team (-1)",
		"resource spawn 2 has no resource_type",
		"resource spawn 3 is empty"])


func test_a_map_without_slots_says_so() -> void:
	var map := _map()
	map.slots.clear()
	map.team_presets.clear()
	assert_array(map.get_warnings()).contains_exactly(["the map has no player slots"])


func test_scene_markers_must_number_the_slots() -> void:
	var root := Node2D.new()
	for slot in [0, 0, 3]:
		var marker := StartPosition2D.new()
		marker.slot = slot
		root.add_child(marker)
		marker.owner = root
	var packed := PackedScene.new()
	assert_int(packed.pack(root)).is_equal(OK)
	root.free()
	var map := _map()
	map.scene = _save(packed, "user://map_markers.tscn")
	assert_array(map.get_warnings()).contains_exactly([
		"scene has 2 start markers for slot 0",
		"scene has a start marker for slot 3, but the map has 2 slots",
		"scene has no start marker for slot 1"])
	map.scene = "res://nothing_here.tscn"
	assert_array(map.get_warnings()).contains_exactly(["scene res://nothing_here.tscn cannot be loaded"])


# #404 review: markers in an instanced sub-scene and in the base of an inherited scene count, as
# read_markers() sees them in the instantiated scene; an override of a marker's slot wins.
func test_scene_markers_in_sub_scenes_and_inherited_scenes_count() -> void:
	var markers := Node3D.new()
	for slot in [0, 1]:
		var marker := StartPosition3D.new()
		marker.name = "Start%d" % slot
		marker.slot = slot
		markers.add_child(marker)
		marker.owner = markers
	var markers_scene := PackedScene.new()
	assert_int(markers_scene.pack(markers)).is_equal(OK)
	markers.free()
	var markers_path := _save(markers_scene, "user://map_markers_sub.tscn")
	var map := _map()

	var outer := Node3D.new()
	var sub := (load(markers_path) as PackedScene).instantiate()
	outer.add_child(sub)
	sub.owner = outer
	var outer_scene := PackedScene.new()
	assert_int(outer_scene.pack(outer)).is_equal(OK)
	outer.free()
	map.scene = _save(outer_scene, "user://map_markers_outer.tscn")
	assert_array(map.get_warnings()).is_empty()

	var inherited := (load(markers_path) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_MAIN_INHERITED)
	var inherited_scene := PackedScene.new()
	assert_int(inherited_scene.pack(inherited)).is_equal(OK)
	inherited.free()
	map.scene = _save(inherited_scene, "user://map_markers_inherited.tscn")
	assert_array(map.get_warnings()).is_empty()

	# The inheriting scene moves Start1 to slot 0: two markers for slot 0, none for slot 1.
	var moved := (load(markers_path) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_MAIN_INHERITED)
	(moved.get_node("Start1") as StartPosition3D).slot = 0
	var moved_scene := PackedScene.new()
	assert_int(moved_scene.pack(moved)).is_equal(OK)
	moved.free()
	map.scene = _save(moved_scene, "user://map_markers_moved.tscn")
	assert_array(map.get_warnings()).contains_exactly([
		"scene has 2 start markers for slot 0",
		"scene has no start marker for slot 1"])


# #468 review: an override of a marker's slot on an editable child of an instanced sub-scene wins, and
# a marker whose script extends StartPosition3D counts, as read_markers() sees both.
func test_scene_markers_with_editable_children_overrides_and_derived_scripts_count() -> void:
	var twice := Node3D.new()
	for i in 2:
		var marker := StartPosition3D.new()
		marker.name = "S%d" % i
		marker.slot = 0
		twice.add_child(marker)
		marker.owner = twice
	var twice_scene := PackedScene.new()
	assert_int(twice_scene.pack(twice)).is_equal(OK)
	twice.free()
	var twice_path := _save(twice_scene, "user://map_markers_twice.tscn")
	var outer := Node3D.new()
	var sub := (load(twice_path) as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	sub.name = "Twice"
	outer.add_child(sub)
	sub.owner = outer
	outer.set_editable_instance(sub, true)
	(sub.get_node("S1") as StartPosition3D).slot = 1
	var outer_scene := PackedScene.new()
	assert_int(outer_scene.pack(outer)).is_equal(OK)
	var map := _map()
	assert_array(map.read_markers(outer)).is_empty()
	outer.free()
	map = _map()
	map.scene = _save(outer_scene, "user://map_markers_editable.tscn")
	assert_array(map.get_warnings()).is_empty()

	var derived := GDScript.new()
	derived.source_code = "extends StartPosition3D\n"
	assert_int(derived.reload()).is_equal(OK)
	var derived_path := _save(derived, "user://derived_start_position.gd")
	var root := Node3D.new()
	for slot in 2:
		var marker := Marker3D.new()
		marker.set_script(load(derived_path))
		marker.set("slot", slot)
		root.add_child(marker)
		marker.owner = root
	var derived_scene := PackedScene.new()
	assert_int(derived_scene.pack(root)).is_equal(OK)
	root.free()
	map = _map()
	map.scene = _save(derived_scene, "user://map_markers_derived.tscn")
	assert_array(map.get_warnings()).is_empty()


func test_read_markers_respects_top_level() -> void:
	var root := Node3D.new()
	var group := Node3D.new()
	group.position = Vector3(5, 0, 5)
	root.add_child(group)
	var marker := StartPosition3D.new()
	marker.top_level = true
	marker.position = Vector3(2, 0, 3)
	group.add_child(marker)
	var map := _map()
	assert_array(map.read_markers(root)).is_empty()
	assert_vector(map.slots[0].start_position).is_equal(Vector2(2, 3))
	root.free()


func test_validation_supports_map_definitions() -> void:
	assert_bool(CohorsValidation.is_supported(MapDefinition.new())).is_true()
	assert_array(CohorsValidation.messages(CohorsValidation.validate_resource(MapDefinition.new()))).contains_exactly([
		"display_name is empty",
		"the map has no player slots",
		"the map has no ground navigation grid (navigation_grids[&\"ground\"])"])


# --- Markers ------------------------------------------------------------------------------------

func test_read_markers_3d_sets_starts_facings_and_spawns_and_keeps_loadouts() -> void:
	var root := Node3D.new()
	root.position = Vector3(10, 0, 0)
	var group := Node3D.new()
	group.position = Vector3(0, 0, 5)
	root.add_child(group)
	var east := StartPosition3D.new()
	east.slot = 1
	east.position = Vector3(2, 0, 1)
	east.rotation.y = PI / 2.0  # forward (-Z) turns to -X
	group.add_child(east)
	var west := StartPosition3D.new()
	west.position = Vector3(-8, 0, 1)
	west.rotation.y = -PI / 2.0  # forward turns to +X
	group.add_child(west)
	var mine := ResourceSpawn3D.new()
	mine.resource_type = "gold"
	mine.amount = 500
	mine.radius = 1.5
	mine.position = Vector3(1, 3, 2)
	root.add_child(mine)
	var map := MapDefinition.new()
	map.slots = [_slot(Vector2.ZERO)]
	map.slots[0].starting_units = {&"worker": 3}
	assert_array(map.read_markers(root)).is_empty()
	root.free()
	assert_int(map.slots.size()).is_equal(2)
	assert_vector(map.slots[0].start_position).is_equal_approx(Vector2(2, 6), Vector2(0.001, 0.001))
	assert_float(map.slots[0].facing).is_equal_approx(0.0, 0.001)
	assert_dict(map.slots[0].starting_units).is_equal({&"worker": 3})
	assert_vector(map.slots[1].start_position).is_equal_approx(Vector2(12, 6), Vector2(0.001, 0.001))
	assert_float(absf(map.slots[1].facing)).is_equal_approx(PI, 0.001)
	assert_int(map.resource_spawns.size()).is_equal(1)
	assert_vector(map.resource_spawns[0].position).is_equal_approx(Vector2(11, 2), Vector2(0.001, 0.001))
	assert_str(map.resource_spawns[0].resource_type).is_equal("gold")
	assert_int(map.resource_spawns[0].amount).is_equal(500)
	assert_float(map.resource_spawns[0].radius).is_equal(1.5)


func test_read_markers_2d_reports_duplicate_and_missing_slots() -> void:
	var root := Node2D.new()
	var start := StartPosition2D.new()
	start.slot = 2
	start.position = Vector2(4, 6)
	start.rotation = PI / 2.0
	root.add_child(start)
	var twin := StartPosition2D.new()
	twin.slot = 2
	root.add_child(twin)
	var spawn := ResourceSpawn2D.new()
	spawn.resource_type = "wood"
	spawn.position = Vector2(1, 1)
	root.add_child(spawn)
	var map := MapDefinition.new()
	var problems := map.read_markers(root)
	root.free()
	assert_int(problems.size()).is_equal(3)
	assert_str(problems[0]).starts_with("slot 2 has two start markers: ")
	assert_array(problems.slice(1)).contains_exactly(["slot 0 has no start marker", "slot 1 has no start marker"])
	assert_int(map.slots.size()).is_equal(3)
	assert_vector(map.slots[2].start_position).is_equal(Vector2(4, 6))
	assert_float(map.slots[2].facing).is_equal_approx(PI / 2.0, 0.001)
	assert_vector(map.slots[2].facing_direction()).is_equal_approx(Vector2(0, 1), Vector2(0.001, 0.001))
	assert_vector(map.resource_spawns[0].position).is_equal(Vector2(1, 1))


# --- Preview ------------------------------------------------------------------------------------

func test_the_preview_renders_ground_blockers_and_markers() -> void:
	var map := _map(_grid(func(cell: Vector2i) -> bool: return cell.x == 8))
	var image := map.bake_preview_image(4)
	assert_vector(Vector2(image.get_size())).is_equal(Vector2(WIDTH * 4, HEIGHT * 4))
	assert_bool(_same_color(image.get_pixel(8 * 4 + 1, 1), MapPreview.BLOCKED_COLOR)).is_true()
	assert_bool(_same_color(image.get_pixel(0, 0), MapPreview.GROUND_COLOR)).is_true()
	# Slot 0 at (2.5, 5.5) and slot 1 at (15.5, 5.5) in their colours, the gold at (4.5, 2.5).
	assert_bool(_same_color(image.get_pixel(10, 22), MapPreview.SLOT_COLORS[0])).is_true()
	assert_bool(_same_color(image.get_pixel(62, 22), MapPreview.SLOT_COLORS[1])).is_true()
	assert_bool(_same_color(image.get_pixel(18, 10), MapPreview.RESOURCE_COLOR)).is_true()


func test_the_minimap_texture_has_ground_and_blockers_only() -> void:
	var map := _map(_grid(func(cell: Vector2i) -> bool: return cell.x == 8))
	var texture := map.bake_minimap_texture(2)
	assert_vector(Vector2(texture.get_size())).is_equal(Vector2(WIDTH * 2, HEIGHT * 2))
	var image := texture.get_image()
	assert_bool(_same_color(image.get_pixel(5, 11), MapPreview.GROUND_COLOR)).is_true()
	assert_bool(_same_color(image.get_pixel(17, 11), MapPreview.BLOCKED_COLOR)).is_true()
	var minimap: TextureRect = auto_free((load("res://addons/cohors/features/vision/minimap.tscn") as PackedScene).instantiate())
	minimap.background_texture = texture
	assert_object(minimap.background_texture).is_same(texture)


# #468 review: a grid that starts away from (0, 0) or covers part of the map is drawn at its place on
# the map rectangle the minimap stretches the texture over; the rest is blocked.
func test_the_minimap_texture_covers_the_map_rectangle() -> void:
	var cost := PackedInt32Array()
	cost.resize(WIDTH * HEIGHT)
	cost.fill(100)
	var elevation := PackedFloat32Array()
	elevation.resize(WIDTH * HEIGHT)
	var blocked := PackedByteArray()
	blocked.resize(WIDTH * HEIGHT)
	var grid: Resource = load(GRID_RESOURCE).new()
	assert_str(grid.set_cells(WIDTH, HEIGHT, 1.0, 8, Vector2(10, 0), cost, elevation, blocked)).is_empty()
	var map := _map(grid)
	map.size = Vector2(WIDTH + 20, HEIGHT)
	var image := map.bake_minimap_texture(2).get_image()
	assert_vector(Vector2(image.get_size())).is_equal(Vector2((WIDTH + 20) * 2, HEIGHT * 2))
	assert_bool(_same_color(image.get_pixel(5, 5), MapPreview.BLOCKED_COLOR)).is_true()  # x = 2.5, off the grid
	assert_bool(_same_color(image.get_pixel(25, 5), MapPreview.GROUND_COLOR)).is_true()  # x = 12.5, on it
	assert_bool(_same_color(image.get_pixel((WIDTH + 15) * 2, 5), MapPreview.BLOCKED_COLOR)).is_true()


func test_without_a_ground_grid_there_is_no_preview() -> void:
	var map := MapDefinition.new()
	assert_object(map.bake_preview_image()).is_null()
	assert_object(map.bake_minimap_texture()).is_null()


func test_a_baked_preview_saves_inline_and_loads_back() -> void:
	var map := _map()
	map.preview = MapDefinition.preview_texture(map.bake_preview_image(2))
	var path := _save(map, "user://preview_map.tres")
	var loaded := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as MapDefinition
	assert_vector(Vector2(loaded.preview.get_size())).is_equal(Vector2(WIDTH * 2, HEIGHT * 2))
	assert_bool(_same_color(loaded.preview.get_image().get_pixel(0, 0), MapPreview.GROUND_COLOR)).is_true()
