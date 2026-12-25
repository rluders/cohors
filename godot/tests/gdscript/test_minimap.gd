extends GdUnitTestSuite
## M5-04: the minimap draws markers by EntityId from the registry and the vision backend, with no node per unit.

const MANAGER_SCENE := "res://addons/cohors/features/vision/vision_manager.tscn"
const MINIMAP_SCENE := "res://addons/cohors/features/vision/minimap.tscn"

class Unit extends BaseEntity:
	pass

## Selection state without the picking setup (SelectionManager needs selectable components).
class FakeSelection extends SelectionManager:
	var chosen: Array[int] = []
	func is_selected(id: int) -> bool:
		return chosen.has(id)

## A camera rig that records where it was asked to centre, and does not pan or edge-scroll by itself.
class FakeRig extends CameraController:
	var centered: Array[Vector3] = []
	func _ready() -> void:
		pass
	func _process(_delta: float) -> void:
		pass
	func center_on(point: Vector3) -> void:
		centered.append(point)

class Unit2D extends Node2D:
	var team: int = 0
	var entity_id: int = EntityId.INVALID
	func _ready() -> void:
		var reg := EntityRegistry.find_for(self)
		if reg != null:
			reg.register(self)

var registry: EntityRegistry
var manager: VisionManager
var minimap: Minimap
var selection: FakeSelection


func before_test() -> void:
	registry = EntityRegistry.new()
	add_child(registry)
	manager = load(MANAGER_SCENE).instantiate()
	manager.fog_size = Vector2i(40, 40)
	add_child(manager)
	selection = FakeSelection.new()
	add_child(selection)
	minimap = load(MINIMAP_SCENE).instantiate()
	minimap.vision_manager = manager
	minimap.selection_manager = selection
	add_child(minimap)


func after_test() -> void:
	minimap.free()
	selection.free()
	manager.free()
	registry.free()


func _unit(team: int, at: Vector3, sight: int = 5) -> Unit:
	var unit := Unit.new()
	unit.team = team
	unit.sight_range = sight
	unit.position = at
	add_child(unit)
	return unit


func _update() -> void:
	manager.step_backend()
	minimap.refresh()


func test_marker_count_equals_entities_visible_to_the_team() -> void:
	_unit(0, Vector3(5.5, 0, 5.5), 4)
	_unit(0, Vector3(7.5, 0, 5.5), 4)
	_unit(1, Vector3(35.5, 0, 35.5), 2)
	_update()
	assert_int(minimap.get_marker_count()).is_equal(2)


func test_hidden_enemy_is_not_drawn_until_revealed() -> void:
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 4)
	var enemy := _unit(1, Vector3(20.5, 0, 5.5), 2)
	_update()
	assert_bool(enemy.is_inside_tree()).is_true() # alive
	assert_array(Array(minimap.get_marker_ids())).not_contains([enemy.entity_id])
	viewer.position = Vector3(17.5, 0, 5.5)
	_update()
	assert_array(Array(minimap.get_marker_ids())).contains([enemy.entity_id])
	assert_int(minimap.get_marker_count()).is_equal(2)


func test_despawn_removes_the_marker() -> void:
	var unit := _unit(0, Vector3(5.5, 0, 5.5), 4)
	_update()
	assert_int(minimap.get_marker_count()).is_equal(1)
	unit.free()
	_update()
	assert_int(minimap.get_marker_count()).is_equal(0)


func test_team_colors_and_selection_markers() -> void:
	var own := _unit(0, Vector3(5.5, 0, 5.5), 8)
	var enemy := _unit(1, Vector3(8.5, 0, 5.5), 2)
	_update()
	assert_that(minimap.get_marker_color(own.entity_id)).is_equal(minimap.team_colors[0])
	assert_that(minimap.get_marker_color(enemy.entity_id)).is_equal(minimap.team_colors[1])
	assert_bool(minimap.is_marker_selected(own.entity_id)).is_false()
	selection.chosen = [own.entity_id]
	minimap.refresh()
	assert_bool(minimap.is_marker_selected(own.entity_id)).is_true()
	assert_bool(minimap.is_marker_selected(enemy.entity_id)).is_false()


func test_positions_are_clamped_to_the_map() -> void:
	assert_that(minimap.world_to_minimap(Vector2(-10, 100))).is_equal(Vector2(0, 1))
	assert_that(minimap.world_to_minimap(Vector2(20, 10))).is_equal(Vector2(0.5, 0.25))


func test_2d_entities_get_markers_too() -> void:
	var unit := Unit2D.new()
	unit.team = 0
	unit.position = Vector2(10.5, 10.5)
	add_child(unit)
	# A 2D entity has no sight range, so it needs a 3D viewer of its team to be tracked as visible.
	_unit(0, Vector3(10.5, 0, 10.5), 3)
	_update()
	assert_int(minimap.get_marker_count()).is_greater_equal(1)


func test_fog_texture_is_the_main_views() -> void:
	_update()
	assert_object(minimap.fog_texture).is_same(manager.get_fog_image_texture())


func test_no_node_per_unit_and_resolution_is_configurable() -> void:
	var before := minimap.find_children("*", "", true, false).size()
	for i in 50:
		_unit(0, Vector3(5 + i * 0.5, 0, 5), 3)
	_update()
	assert_int(minimap.find_children("*", "", true, false).size()).is_equal(before)
	assert_int(minimap.get_marker_count()).is_equal(50)
	minimap.resolution = Vector2i(128, 64)
	assert_that((minimap.find_child("CombinedViewport") as SubViewport).size).is_equal(Vector2i(128, 64))


func _minimap_box() -> void:
	minimap.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	minimap.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	minimap.size = Vector2(100, 100)


func _press(at: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = true
	event.position = at
	minimap._gui_input(event)


func _drag(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.position = at
	minimap._gui_input(event)


## A rig at (20, 0, 20) with its camera 10 above, looking straight down.
func _top_down_rig() -> FakeRig:
	var rig := FakeRig.new()
	var lens := Camera3D.new()
	lens.position = Vector3(0, 10, 0)
	lens.rotation_degrees = Vector3(-90, 0, 0)
	rig.add_child(lens)
	rig.camera = lens
	rig.position = Vector3(20, 0, 20)
	add_child(rig)
	return auto_free(rig)


func test_minimap_to_world_inverts_world_to_minimap() -> void:
	for p in [Vector2(0, 0), Vector2(20, 10), Vector2(3.5, 37.25), Vector2(40, 40)]:
		assert_vector(minimap.minimap_to_world(minimap.world_to_minimap(p))).is_equal_approx(p, Vector2(0.001, 0.001))
	assert_vector(minimap.minimap_to_world(Vector2(1.5, -0.5))).is_equal(Vector2(40, 0))


func test_left_click_centres_the_camera_and_emits() -> void:
	_minimap_box()
	var rig := _top_down_rig()
	minimap.camera = rig
	var clicks: Array = []
	minimap.minimap_clicked.connect(func(world: Vector2, button: int) -> void: clicks.append([world, button]))
	_press(Vector2(25, 50))
	assert_array(rig.centered).is_equal([Vector3(10, 0, 20)])
	assert_array(clicks).is_equal([[Vector2(10, 20), MOUSE_BUTTON_LEFT]])


func test_right_click_only_emits() -> void:
	_minimap_box()
	var rig := _top_down_rig()
	minimap.camera = rig
	var clicks: Array = []
	minimap.minimap_clicked.connect(func(world: Vector2, button: int) -> void: clicks.append([world, button]))
	_press(Vector2(50, 50), MOUSE_BUTTON_RIGHT)
	assert_array(rig.centered).is_empty()
	assert_array(clicks).is_equal([[Vector2(20, 20), MOUSE_BUTTON_RIGHT]])


func test_without_a_camera_a_click_only_emits() -> void:
	_minimap_box()
	var clicks: Array = []
	minimap.minimap_clicked.connect(func(world: Vector2, button: int) -> void: clicks.append([world, button]))
	_press(Vector2(50, 75))
	assert_array(clicks).is_equal([[Vector2(20, 30), MOUSE_BUTTON_LEFT]])
	minimap.refresh()
	assert_int(minimap.get_camera_footprint().size()).is_equal(0)


func test_drag_past_the_edge_clamps_to_the_map() -> void:
	_minimap_box()
	var rig := _top_down_rig()
	minimap.camera = rig
	_drag(Vector2(150, -20))
	_drag(Vector2(-5, 250))
	assert_array(rig.centered).is_equal([Vector3(40, 0, 0), Vector3(0, 0, 40)])


func test_3d_footprint_is_four_ground_corners_around_a_top_down_camera() -> void:
	minimap.camera = _top_down_rig()
	minimap.refresh()
	var footprint := minimap.get_camera_footprint()
	assert_int(footprint.size()).is_equal(4)
	var centre := (footprint[0] + footprint[1] + footprint[2] + footprint[3]) / 4.0
	assert_vector(centre).is_equal_approx(Vector2(0.5, 0.5), Vector2(0.01, 0.01))
	assert_float(footprint[0].x).is_less(footprint[1].x)
	assert_float(footprint[0].y).is_less(footprint[3].y)


func test_3d_footprint_is_empty_when_the_view_reaches_the_horizon() -> void:
	var rig := _top_down_rig()
	rig.camera.rotation_degrees = Vector3(0, 0, 0) # looking level: top corners never hit the ground
	minimap.camera = rig
	minimap.refresh()
	assert_int(minimap.get_camera_footprint().size()).is_equal(0)


func test_2d_footprint_is_the_visible_rect() -> void:
	var camera_2d := CameraController2D.new()
	camera_2d.edge_scroll_enabled = false
	camera_2d.position = Vector2(20, 20)
	camera_2d.zoom = Vector2(100, 100)
	add_child(camera_2d)
	auto_free(camera_2d)
	minimap.camera = camera_2d
	minimap.refresh()
	var footprint := minimap.get_camera_footprint()
	var half := camera_2d.get_viewport_rect().size / 100.0 * 0.5 / 40.0
	assert_int(footprint.size()).is_equal(4)
	assert_vector(footprint[0]).is_equal_approx(Vector2(0.5, 0.5) - half, Vector2(0.001, 0.001))
	assert_vector(footprint[2]).is_equal_approx(Vector2(0.5, 0.5) + half, Vector2(0.001, 0.001))


func test_click_centres_a_2d_camera() -> void:
	_minimap_box()
	var camera_2d := CameraController2D.new()
	camera_2d.edge_scroll_enabled = false
	add_child(camera_2d)
	auto_free(camera_2d)
	minimap.camera = camera_2d
	_press(Vector2(75, 25))
	assert_vector(camera_2d.position).is_equal(Vector2(30, 10))


func _background_node() -> TextureRect:
	return minimap.find_child("BackgroundTexture") as TextureRect


func _ground_texture() -> ImageTexture:
	return ImageTexture.create_from_image(Image.create(4, 4, false, Image.FORMAT_RGB8))


func test_without_a_background_texture_only_the_color_shows() -> void:
	var color_node := minimap.find_child("BackgroundColor") as ColorRect
	assert_object(minimap.background_texture).is_null()
	assert_bool(_background_node().visible).is_false()
	assert_that(color_node.color).is_equal(Color(1, 0, 0, 1))
	minimap.background_color = Color(0.2, 0.3, 0.1)
	assert_that(color_node.color).is_equal(Color(0.2, 0.3, 0.1))


func test_background_texture_can_be_set_changed_and_cleared_at_runtime() -> void:
	var first := _ground_texture()
	var second := _ground_texture()
	minimap.background_texture = first
	assert_object(_background_node().texture).is_same(first)
	assert_bool(_background_node().visible).is_true()
	minimap.background_texture = second
	assert_object(_background_node().texture).is_same(second)
	minimap.background_texture = null
	assert_object(_background_node().texture).is_null()
	assert_bool(_background_node().visible).is_false()


func test_background_texture_set_before_ready_is_applied() -> void:
	var texture := _ground_texture()
	var other: Minimap = auto_free(load(MINIMAP_SCENE).instantiate())
	other.vision_manager = manager
	other.background_texture = texture
	other.background_color = Color.BLACK
	add_child(other)
	assert_object((other.find_child("BackgroundTexture") as TextureRect).texture).is_same(texture)
	assert_that((other.find_child("BackgroundColor") as ColorRect).color).is_equal(Color.BLACK)


func test_background_texture_covers_the_map_below_the_fog() -> void:
	minimap.background_texture = _ground_texture()
	minimap.resolution = Vector2i(128, 64)
	var viewport := minimap.find_child("CombinedViewport") as SubViewport
	var background := _background_node()
	var fog := minimap.find_child("FogOfWarTexture") as TextureRect
	# The whole offscreen texture is the map rectangle: the picture is stretched over all of it.
	assert_that(background.position).is_equal(Vector2.ZERO)
	assert_that(background.size).is_equal(Vector2(viewport.size))
	assert_int(background.stretch_mode).is_equal(TextureRect.STRETCH_SCALE)
	# Drawn in child order: color, then the picture, then the fog multiplied over both.
	assert_object(background.get_parent()).is_same(viewport)
	assert_object(fog.get_parent()).is_same(viewport)
	assert_int((minimap.find_child("BackgroundColor") as ColorRect).get_index()).is_less(background.get_index())
	assert_int(background.get_index()).is_less(fog.get_index())
	assert_int((fog.material as CanvasItemMaterial).blend_mode).is_equal(CanvasItemMaterial.BLEND_MODE_MUL)
	# Markers are drawn by the Minimap itself over the composed texture, never inside the viewport.
	assert_object(minimap.texture).is_instanceof(ViewportTexture)
