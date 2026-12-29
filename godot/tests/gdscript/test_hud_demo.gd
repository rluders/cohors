extends GdUnitTestSuite
## #416: the HUD demo runs the base-builder scenario with the resource bar, the selection panel, the control
## group bar, the production queue and the minimap frame below one HudContext, in 2D and 3D. The minimap maps
## the whole world, a right click on it orders the selected footman there, a raid pings the minimap, and Y swaps the theme without changing state.

const SCENES := {2: "res://demo/hud/hud_2d.tscn", 3: "res://demo/hud/hud_3d.tscn"}
const MAX_STEPS := 1500


func _boot(dimension: int) -> Node:
	var scene: Node = (load(SCENES[dimension]) as PackedScene).instantiate()
	scene.autoplay = false
	add_child(scene)
	return auto_free(scene)


## Places the building and steps until the first footman is out.
func _first_footman(demo: Node) -> Node:
	demo.place_building(Vector2(-4, 0))
	var steps := 0
	while demo.units.is_empty() and steps < MAX_STEPS:
		demo.queue_unit()
		demo.step()
		steps += 1
	assert_int(demo.units.size()).is_equal(1)
	return demo.units[0]


func _press(minimap: Minimap, at: Vector2, button: MouseButton) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = true
	event.position = at
	minimap._gui_input(event)


func test_every_hud_piece_is_on_screen_and_bound(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	await get_tree().process_frame
	var hud: HudContext = demo.hud
	for piece: Control in [demo.resource_bar, demo.selection_panel, demo.control_group_bar, demo.production_queue, demo.minimap_frame, demo.theme_button]:
		assert_object(piece.get_parent()).is_same(hud)
	assert_array(Array(hud.warnings)).is_empty()
	assert_object(demo.minimap_frame.context).is_same(hud)
	assert_object(demo.minimap_frame.minimap.camera).is_same(demo.camera_rig)
	# The world sits inside the map the minimap and the fog cover: the building and the mine are not clamped.
	demo.place_building(Vector2(-4, 0))
	for host: Node in [demo.building, demo.mine_host]:
		var plane: Vector2 = Vector2(host.global_position.x, host.global_position.z) if dimension == 3 else host.global_position
		var uv: Vector2 = demo.minimap_frame.minimap.world_to_minimap(plane)
		assert_bool(uv.x > 0.0 and uv.x < 1.0 and uv.y > 0.0 and uv.y < 1.0).override_failure_message(
			"%s maps to %s" % [host, uv]).is_true()


func test_a_right_click_on_the_minimap_orders_the_selected_footman(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	await get_tree().process_frame
	var footman := _first_footman(demo)
	demo.select_footmen()
	assert_array(demo.selection.get_selected_ids()).is_equal([footman.entity_id])
	var minimap: Minimap = demo.minimap_frame.minimap
	var at := minimap.size * Vector2(0.75, 0.5)
	_press(minimap, at, MOUSE_BUTTON_RIGHT)
	demo.commands.dispatch()
	var expected: Vector2 = demo.ground_of_world(demo.minimap_frame.map_point(minimap.local_to_world(at)))
	assert_vector(demo.move_target(footman)).is_equal_approx(expected, Vector2(0.001, 0.001))
	assert_bool(demo.is_harvesting(footman)).is_false()
	# The selection panel shows the order the CommandManager gave.
	assert_int(demo.selection_panel.model.get_layout()).is_equal(SelectionPanelModel.Layout.SINGLE)


func test_a_raid_pings_the_minimap_once_per_place(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	await get_tree().process_frame
	var footman := _first_footman(demo)
	# Far from the building and the exit, which the scenario's own raids may have pinged already.
	GenreDemoView.place(dimension, footman, Vector2(-10, -6))
	var model: MinimapFrameModel = demo.minimap_frame.model
	var pings := model.ping_count()
	demo.raids = 0  # the footman next
	assert_bool(demo.raid()).is_true()
	assert_int(model.ping_count()).is_equal(pings + 1)
	var plane: Vector2 = Vector2(footman.global_position.x, footman.global_position.z) if dimension == 3 else footman.global_position
	assert_vector(model.get_pings()[model.ping_count() - 1]).is_equal_approx(plane, Vector2(0.001, 0.001))
	demo.raids = 0
	demo.raid()  # the same footman again, within the interval: throttled
	assert_int(model.ping_count()).is_equal(pings + 1)


func test_y_swaps_the_theme_and_nothing_else(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	await get_tree().process_frame
	_first_footman(demo)
	demo.select_footmen()
	var gold_label := demo.resource_bar.get_item("gold").get_node(^"Amount") as Label
	var before := [gold_label.text, demo.selection_panel.model.get_layout(), demo.selection.get_selected_ids()]
	var neutral: Theme = demo.hud.theme
	var alt: Theme = demo.swap_theme()
	assert_object(alt).is_not_same(neutral)
	assert_str(alt.resource_path).is_equal(demo.ALT_THEME)
	await get_tree().process_frame
	assert_array([gold_label.text, demo.selection_panel.model.get_layout(), demo.selection.get_selected_ids()]).is_equal(before)
	assert_that(demo.minimap_frame.minimap.footprint_color).is_equal(alt.get_color(&"footprint_color", &"HudMinimapPing"))
	assert_object(demo.swap_theme()).is_same(neutral)
