extends GdUnitTestSuite
## #396: the scene templates of the Cohors > New... menu. Each template is written to disk as plain scenes
## and .tres files, loaded back, instantiated and run for a few ticks headless. The acceptance path is
## covered in 2D and 3D: a new RTS map plus a new unit dropped into it boots, the unit is selected by a
## click at its screen position and moves when the ground is right-clicked, with no script of its own.

const SceneTemplates := preload("res://addons/cohors/editor/templates/scene_templates.gd")
const ROOT := "user://test_scene_templates"
const EPSILON := 0.001

var folder := ""
var viewport: SubViewport


func before_test() -> void:
	folder = ROOT.path_join(str(Time.get_ticks_usec()))
	viewport = SubViewport.new()
	viewport.size = Vector2i(1280, 720)
	viewport.own_world_3d = true
	add_child(viewport)


func after_test() -> void:
	if viewport != null:
		viewport.free()
	_remove_tree(ROOT)


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	for file in dir.get_files():
		dir.remove(file)
	DirAccess.remove_absolute(path)


func _write(kind: StringName, params: Dictionary) -> Dictionary:
	var full := params.duplicate()
	full["folder"] = folder
	var result := SceneTemplates.write(kind, full)
	assert_str(result["error"]).override_failure_message("write %s: %s" % [kind, result["error"]]).is_empty()
	for path: String in result["files"]:
		assert_bool(FileAccess.file_exists(path)).override_failure_message("%s missing" % path).is_true()
	return result


## A new map, booted in the test viewport, after `extra` scenes were dropped into its Entities node at
## the given ground-plane points.
func _boot_map(dimension: int, extra: Array = [], ticks: int = 5) -> Node:
	var result := _write(SceneTemplates.MAP, {"name": "Test Map", "dimension": dimension, "map_width": 32, "map_height": 24})
	var map: Node = (load(result["scene"]) as PackedScene).instantiate()
	for entry: Array in extra:
		var node: Node = (load(entry[0]) as PackedScene).instantiate()
		var point: Vector2 = entry[1]
		node.set("position", _world(dimension, point))
		map.get_node("Entities").add_child(node)
	viewport.add_child(map)
	for i in ticks:
		await get_tree().physics_frame
	return map


func _plane(node: Node) -> Vector2:
	var p: Variant = node.get("global_position")
	return Vector2(p.x, p.z) if p is Vector3 else p


func _screen(map: Node, point: Vector2) -> Vector2:
	return Picking.for_viewport(viewport).world_to_screen(_world(2 if map is Node2D else 3, point))


## `point` on the ground plane as a world position: itself in 2D, (x, 0, y) in 3D.
func _world(dimension: int, point: Vector2) -> Variant:
	if dimension == 2:
		return point
	return Vector3(point.x, 0.0, point.y)


func test_the_map_writes_plain_scenes_and_resources_that_use_only_addon_scripts() -> void:
	for dimension in [2, 3]:
		folder = ROOT.path_join("plain_%d" % dimension)
		var result := _write(SceneTemplates.MAP, {"name": "Forest Map", "dimension": dimension})
		var files: PackedStringArray = result["files"]
		assert_str(result["scene"]).is_equal(folder.path_join("forest_map.tscn"))
		assert_array(Array(files)).contains_exactly_in_any_order(Array(SceneTemplates.planned_files(SceneTemplates.MAP,
			{"name": "Forest Map", "folder": folder})))
		for path in files:
			var text := FileAccess.get_file_as_string(path)
			var at := text.find("type=\"Script\"")
			while at >= 0:
				var line := text.substr(at, text.find("\n", at) - at)
				assert_bool(line.contains("path=\"res://addons/cohors/")).override_failure_message(
					"%s uses a script outside the addon: %s" % [path, line]).is_true()
				at = text.find("type=\"Script\"", at + 1)
		var grid: Resource = load(folder.path_join("forest_map_navigation_grid.tres"))
		assert_int(grid.width_cells()).is_equal(64)
		assert_int(grid.height_cells()).is_equal(64)
		assert_float(grid.cell_size()).is_equal(SceneTemplates.CELL_2D if dimension == 2 else SceneTemplates.CELL_3D)
		var channel := load(folder.path_join("forest_map_selection_events.tres")) as EventChannel
		assert_str(String(channel.domain)).is_equal("selection")


## #404: a new map has two start markers a MapDefinition reads, and it validates on the map's own grid.
func test_a_new_map_has_start_markers_a_map_definition_reads_and_validates() -> void:
	for dimension in [2, 3]:
		folder = ROOT.path_join("starts_%d" % dimension)
		var result := _write(SceneTemplates.MAP, {"name": "Start Map", "dimension": dimension, "map_width": 32, "map_height": 24})
		var cell := SceneTemplates.CELL_2D if dimension == 2 else SceneTemplates.CELL_3D
		var size := Vector2(32, 24) * cell
		var map := MapDefinition.new()
		map.display_name = "Start Map"
		map.size = size
		map.scene = result["scene"]
		map.navigation_grids = {MovementDomain.GROUND: load(folder.path_join("start_map_navigation_grid.tres"))}
		var root: Node = (load(result["scene"]) as PackedScene).instantiate()
		assert_array(map.read_markers(root)).is_empty()
		root.free()
		assert_int(map.slots.size()).is_equal(2)
		assert_vector(map.slots[0].start_position).is_equal_approx(size * 0.25, Vector2(EPSILON, EPSILON))
		assert_vector(map.slots[1].start_position).is_equal_approx(size * 0.75, Vector2(EPSILON, EPSILON))
		# Each start faces the centre.
		var toward := (size * 0.5 - map.slots[0].start_position).normalized()
		assert_vector(map.slots[0].facing_direction()).is_equal_approx(toward, Vector2(EPSILON, EPSILON))
		assert_vector(map.slots[1].facing_direction()).is_equal_approx(-toward, Vector2(EPSILON, EPSILON))
		assert_array(map.get_warnings()).is_empty()


func test_3d_map_and_a_new_unit_run_select_and_move_without_a_script() -> void:
	await _check_select_and_move(3)


func test_2d_map_and_a_new_unit_run_select_and_move_without_a_script() -> void:
	await _check_select_and_move(2)


func _check_select_and_move(dimension: int) -> void:
	var cell := SceneTemplates.CELL_2D if dimension == 2 else SceneTemplates.CELL_3D
	var unit_scene: String = _write(SceneTemplates.UNIT, {"name": "Scout", "dimension": dimension, "attack": "ranged", "speed": 8.0 * cell,
		"health": 60})["scene"]
	var start := Vector2(13.0, 10.0) * cell
	var map := await _boot_map(dimension, [[unit_scene, start]])
	var registry: EntityRegistry = map.get_node("EntityRegistry")
	var scout: Node = map.get_node("Entities/Scout")
	var placeholder: Node = map.get_node("Entities/PlaceholderUnit")
	assert_bool(EntityId.is_valid(scout.entity_id)).is_true()
	assert_bool(EntityId.is_valid(placeholder.entity_id)).is_true()
	assert_int(registry.live_ids().size()).is_equal(2)
	assert_int((map.get_node("MovementSystem") as MovementSystem).get_mover_count()).is_equal(2)
	var minimap: Node = map.get_node("HUD/MinimapPanel/Minimap")
	assert_int(minimap.get_marker_count()).is_equal(2)

	# A click on the unit selects it (its pick body under the default PickingProfile), and only it.
	var selection: SelectionManager = map.get_node("RTSController/SelectionManager")
	selection.select_at(_screen(map, start))
	assert_array(selection.get_selected_ids()).contains_exactly([scout.entity_id])
	assert_bool(scout.get_node("SelectionRing").visible).is_true()
	var controller: RTSController = map.get_node("RTSController")
	assert_array(controller.selected_ids).contains_exactly([scout.entity_id])

	# A right click on the ground is a MOVE through the order channel, and the unit walks there.
	var commands: CommandManager = map.get_node("RTSController/CommandManager")
	var goal := Vector2(19.0, 14.0) * cell
	var issued := commands.issue_at(_screen(map, goal))
	assert_int(issued.size()).is_equal(1)
	assert_str(String(issued[0].type)).is_equal(String(Command.MOVE))
	var start_distance := _plane(scout).distance_to(goal)
	for i in 240:
		await get_tree().physics_frame
	assert_object(controller.last_order).is_not_null()
	assert_str(String(controller.last_order.name)).is_equal(String(GameEvents.ORDER_ISSUED))
	assert_float(_plane(scout).distance_to(goal)).is_less(start_distance * 0.25)
	# The placeholder unit was not selected and did not move.
	assert_float(_plane(placeholder).distance_to(Vector2(16.0, 12.0) * cell)).is_less(cell * 0.1)


func test_unit_parameters_reach_the_scene() -> void:
	for dimension in [2, 3]:
		folder = ROOT.path_join("unit_%d" % dimension)
		var melee: Node = load(_write(SceneTemplates.UNIT, {"name": "Footman", "dimension": dimension, "team": 1, "speed": 3.0,
			"health": 250})["scene"]).instantiate()
		var archer: Node = load(_write(SceneTemplates.UNIT, {"name": "Archer", "dimension": dimension, "attack": "ranged"})["scene"]).instantiate()
		assert_object(melee).is_instanceof(UnitEntity2D if dimension == 2 else UnitEntity)
		assert_int(melee.team).is_equal(1)
		assert_float(melee.movement_profile.max_speed).is_equal_approx(3.0, EPSILON)
		assert_str(melee.movement_profile.resource_path).is_equal(folder.path_join("footman_movement.tres"))
		assert_int((BaseComponent.find_on(melee, DamageableComponent) as DamageableComponent).max_health).is_equal(250)
		assert_object(BaseComponent.find_on(melee, MeleeAttackComponent)).is_not_null()
		assert_object(BaseComponent.find_on(melee, SelectableComponent)).is_not_null()
		assert_object(BaseComponent.find_on(archer, ProjectileAttackComponent)).is_not_null()
		assert_object((BaseComponent.find_on(archer, ProjectileAttackComponent) as ProjectileAttackComponent).projectile).is_not_null()
		var default_speed := SceneTemplates.DEFAULT_SPEED_2D if dimension == 2 else SceneTemplates.DEFAULT_SPEED_3D
		assert_float(archer.movement_profile.max_speed).is_equal_approx(default_speed, EPSILON)
		assert_int(archer.team).is_equal(0)
		melee.free()
		archer.free()


func test_building_and_resource_node_run_in_a_new_map() -> void:
	for dimension in [2, 3]:
		folder = ROOT.path_join("entities_%d" % dimension)
		var cell := SceneTemplates.CELL_2D if dimension == 2 else SceneTemplates.CELL_3D
		var barracks: String = _write(SceneTemplates.BUILDING, {"name": "Barracks", "dimension": dimension, "team": 0})["scene"]
		var mine: String = _write(SceneTemplates.RESOURCE_NODE, {"name": "Gold Mine", "dimension": dimension})["scene"]
		var map := await _boot_map(dimension, [[barracks, Vector2(6, 6) * cell], [mine, Vector2(26, 18) * cell]])
		var building: Node = map.get_node("Entities/Barracks")
		var resource: Node = map.get_node("Entities/GoldMine")
		assert_object(building).is_instanceof(BuildingEntity2D if dimension == 2 else BuildingEntity)
		assert_object(resource).is_instanceof(ResourceEntity2D if dimension == 2 else ResourceEntity)
		assert_bool(EntityId.is_valid(building.entity_id)).is_true()
		assert_bool(EntityId.is_valid(resource.entity_id)).is_true()
		assert_int((building.get_component(DamageableComponent) as DamageableComponent).max_health).is_equal(500)
		assert_int(resource.get_remaining_resources()).is_equal(1000)
		assert_int(resource.collect_resources(10)).is_equal(10)
		assert_int(resource.get_remaining_resources()).is_equal(990)
		var selection: SelectionManager = map.get_node("RTSController/SelectionManager")
		selection.select_at(_screen(map, Vector2(6, 6) * cell))
		assert_array(selection.get_selected_ids()).contains_exactly([building.entity_id])
		map.queue_free()
		await get_tree().process_frame


func test_write_refuses_bad_parameters_and_existing_files() -> void:
	assert_str(SceneTemplates.validate(SceneTemplates.UNIT, {"name": "  "})).is_not_empty()
	assert_str(SceneTemplates.validate(SceneTemplates.MAP, {"name": "M", "map_width": 2})).is_not_empty()
	assert_str(SceneTemplates.validate(SceneTemplates.UNIT, {"name": "U", "attack": "magic"})).is_not_empty()
	assert_str(SceneTemplates.validate(&"castle", {"name": "C"})).is_not_empty()
	assert_str(SceneTemplates.file_base("Forest Map 2")).is_equal("forest_map_2")
	assert_str(SceneTemplates.node_name("forest map")).is_equal("ForestMap")
	_write(SceneTemplates.BUILDING, {"name": "Tower"})
	var again := SceneTemplates.write(SceneTemplates.BUILDING, {"name": "Tower", "folder": folder})
	assert_str(again["error"]).contains("already exists")
	assert_array(Array(again["files"])).is_empty()


## Records the EditorPlugin calls the editor module makes. Like the editor, it frees a submenu on removal.
class FakePlugin extends Node:
	var menus := {}

	func add_tool_submenu_item(menu_name: String, submenu: PopupMenu) -> void:
		menus[menu_name] = submenu

	func remove_tool_menu_item(menu_name: String) -> void:
		if menus.has(menu_name):
			menus[menu_name].free()
		menus.erase(menu_name)


func test_the_cohors_new_menu_opens_the_dialog_and_writes_the_template() -> void:
	var plugin: FakePlugin = auto_free(FakePlugin.new())
	add_child(plugin)
	var module: EditorModule = load("res://addons/cohors/editor/modules/scene_templates_editor_module.gd").new()
	module.enter(plugin)
	var menu: PopupMenu = plugin.menus.get("Cohors")
	assert_object(menu).is_not_null()
	assert_int(menu.item_count).is_equal(4)
	for i in menu.item_count:
		assert_str(menu.get_item_text(i)).starts_with("New ")

	# New > RTS map: the map rows show, the unit rows do not.
	menu.id_pressed.emit(menu.get_item_id(0))
	var dialog: ConfirmationDialog = module.dialog
	assert_str(String(dialog.kind)).is_equal(String(SceneTemplates.MAP))
	assert_bool(dialog.width_spin.visible).is_true()
	assert_bool(dialog.attack_option.visible).is_false()
	dialog.name_edit.text = "Dialog Map"
	dialog.folder_edit.text = folder
	dialog.width_spin.value = 40
	dialog.set_dimension(3)
	dialog.confirmed.emit()
	assert_str(module.last_result["error"]).is_empty()
	var map: Node = auto_free(load(folder.path_join("dialog_map.tscn")).instantiate())
	assert_object(map).is_instanceof(Node3D)
	assert_int(load(folder.path_join("dialog_map_navigation_grid.tres")).width_cells()).is_equal(40)

	# New > Unit in 2D: the speed follows the dimension, and the unit fields reach the scene.
	menu.id_pressed.emit(menu.get_item_id(1))
	assert_bool(dialog.attack_option.visible).is_true()
	assert_bool(dialog.width_spin.visible).is_false()
	dialog.name_edit.text = "Archer"
	dialog.folder_edit.text = folder
	dialog.set_dimension(2)
	assert_float(dialog.speed_spin.value).is_equal_approx(SceneTemplates.DEFAULT_SPEED_2D, EPSILON)
	dialog.attack_option.select(1)
	dialog.health_spin.value = 75
	dialog.team_spin.value = 2
	dialog.confirmed.emit()
	assert_str(module.last_result["error"]).is_empty()
	var archer: Node = auto_free(load(folder.path_join("archer.tscn")).instantiate())
	assert_object(archer).is_instanceof(UnitEntity2D)
	assert_int(archer.team).is_equal(2)
	assert_object(BaseComponent.find_on(archer, ProjectileAttackComponent)).is_not_null()
	assert_int((BaseComponent.find_on(archer, DamageableComponent) as DamageableComponent).max_health).is_equal(75)

	# An invalid name disables Create and says why.
	dialog.name_edit.text = "!!"
	dialog.name_edit.text_changed.emit("!!")
	assert_bool(dialog.get_ok_button().disabled).is_true()
	assert_str(dialog.files_label.text).contains("name")

	module.exit(plugin)
	assert_bool(plugin.menus.has("Cohors")).is_false()
	await get_tree().process_frame


func test_a_new_map_names_the_input_actions_it_needs() -> void:
	# This project defines them all; a new one has none, and the module adds what is missing.
	assert_array(Array(SceneTemplates.missing_input_actions())).is_empty()
	for action: String in SceneTemplates.INPUT_ACTIONS:
		assert_bool(InputMap.has_action(action)).override_failure_message("%s is not an action" % action).is_true()
		var events: Array = SceneTemplates.input_action_setting(action)["events"]
		assert_int((events[0] as InputEventMouseButton).button_index).is_equal(SceneTemplates.INPUT_ACTIONS[action])
	assert_int((SceneTemplates.input_action_setting("command")["events"][0] as InputEventMouseButton).button_index).is_equal(MOUSE_BUTTON_RIGHT)


## A project settings store with no input actions whose first `failures` saves fail. `saved` is what the
## last successful save wrote; set_setting(key, null) erases, as on ProjectSettings.
class FailingSettings extends RefCounted:
	var values := {}
	var saved := {}
	var failures := 1
	var saves := 0

	func has_setting(key: String) -> bool:
		return values.has(key)

	func set_setting(key: String, value: Variant) -> void:
		if value == null:
			values.erase(key)
		else:
			values[key] = value

	func save() -> Error:
		saves += 1
		if failures > 0:
			failures -= 1
			return ERR_FILE_CANT_WRITE
		saved = values.duplicate(true)
		return OK


func test_a_failed_input_action_save_is_retried_by_the_next_map() -> void:
	var module: EditorModule = auto_free(load("res://addons/cohors/editor/modules/scene_templates_editor_module.gd").new())
	var store := FailingSettings.new()
	module.store = store
	assert_int(module.add_missing_input_actions()).is_equal(ERR_FILE_CANT_WRITE)
	assert_array(Array(SceneTemplates.missing_input_actions(store))).contains_exactly_in_any_order(SceneTemplates.INPUT_ACTIONS.keys())
	assert_int(module.add_missing_input_actions()).is_equal(OK)
	assert_int(store.saves).is_equal(2)
	for action: String in SceneTemplates.INPUT_ACTIONS:
		assert_bool(store.saved.has("input/" + action)).override_failure_message("%s not saved" % action).is_true()
	# Nothing is missing any more: a third map saves nothing.
	assert_int(module.add_missing_input_actions()).is_equal(OK)
	assert_int(store.saves).is_equal(2)


func test_a_failed_last_save_leaves_no_file_of_the_run() -> void:
	for kind: StringName in [SceneTemplates.MAP, SceneTemplates.UNIT]:
		var params := {"name": "Broken", "folder": folder.path_join(kind)}
		var files := SceneTemplates.planned_files(kind, params)
		# A directory where the scene goes: the existence check passes, the last save (the scene) fails.
		assert_int(DirAccess.make_dir_recursive_absolute(files[0])).is_equal(OK)
		var result := SceneTemplates.write(kind, params)
		assert_str(result["error"]).contains("Cannot save " + files[0])
		assert_array(Array(result["files"])).is_empty()
		for i in range(1, files.size()):
			assert_bool(FileAccess.file_exists(files[i])).override_failure_message("%s left behind" % files[i]).is_false()
