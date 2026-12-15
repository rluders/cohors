extends GdUnitTestSuite
## M1-10: the 2D sandbox selects with the shared SelectionManager, and the 2D camera clamps and zooms.

const SANDBOX_2D := "res://demo/sandbox/sandbox_2d.tscn"

var viewport: SubViewport
var sandbox: Node2D


func before_test() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(800, 600)
	add_child(viewport)
	sandbox = (load(SANDBOX_2D) as PackedScene).instantiate()
	viewport.add_child(sandbox)
	(sandbox.get_node("SelectionManager") as SelectionManager).set_process(false)
	(sandbox.get_node("Camera") as CameraController2D).set_process(false)
	await get_tree().physics_frame
	await get_tree().physics_frame


func after_test() -> void:
	remove_child(viewport)
	viewport.free()


func _unit() -> Node2D:
	return sandbox.get_node("Unit")


func _selection() -> SelectionManager:
	return sandbox.get_node("SelectionManager")


func _unit_on_screen() -> Vector2:
	return Picking.for_viewport(viewport).world_to_screen(_unit().global_position)


func test_click_selects_the_2d_unit_by_id() -> void:
	var unit := _unit()
	assert_bool(EntityId.is_valid(unit.entity_id)).is_true()
	_selection().select_at(_unit_on_screen())
	assert_array(_selection().get_selected_ids()).contains_exactly([unit.entity_id])
	assert_bool(unit.is_selected).is_true()
	_selection().select_at(_unit_on_screen() + Vector2(200, 200))
	assert_array(_selection().get_selected_ids()).is_empty()
	assert_bool(unit.is_selected).is_false()


func test_box_selection_respects_the_rectangle_and_team() -> void:
	var unit := _unit()
	var around := Rect2(_unit_on_screen() - Vector2(10, 10), Vector2(20, 20))
	_selection().select_in_rect(around)
	assert_array(_selection().get_selected_ids()).contains_exactly([unit.entity_id])
	_selection().select_in_rect(Rect2(_unit_on_screen() + Vector2(50, 50), Vector2(100, 100)))
	assert_array(_selection().get_selected_ids()).is_empty()
	unit.team = 1
	_selection().select_in_rect(around)
	assert_array(_selection().get_selected_ids()).is_empty()


func test_2d_camera_clamps_to_bounds_and_zoom_limits() -> void:
	var camera: CameraController2D = sandbox.get_node("Camera")
	var bounds: Rect2 = camera.map_bounds
	assert_bool(bounds.has_area()).is_true()
	for i in 200:
		camera.pan(Vector2(1, 1), 0.1)
	assert_vector(camera.position).is_equal(bounds.end)
	for i in 200:
		camera.pan(Vector2(-1, -1), 0.1)
	assert_vector(camera.position).is_equal(bounds.position)
	for i in 50:
		camera.zoom_by(camera.zoom_step)
	assert_float(camera.zoom.x).is_equal_approx(camera.max_zoom, 0.0001)
	for i in 50:
		camera.zoom_by(-camera.zoom_step)
	assert_float(camera.zoom.x).is_equal_approx(camera.min_zoom, 0.0001)


func test_edge_margin_is_clamped_for_tiny_windows() -> void:
	var camera: CameraController2D = auto_free(CameraController2D.new())
	camera.edge_scroll_margin = 50
	assert_vector(camera.edge_direction(Vector2(10, 10), Vector2(20, 20))).is_equal(Vector2.ZERO)
	assert_vector(camera.edge_direction(Vector2(1, 10), Vector2(20, 20))).is_equal(Vector2(-1, 0))
	assert_vector(camera.edge_direction(Vector2(400, 300), Vector2(800, 600))).is_equal(Vector2.ZERO)
	assert_vector(camera.edge_direction(Vector2(790, 590), Vector2(800, 600))).is_equal(Vector2(1, 1))


func test_only_the_3d_seam_reads_the_3d_camera() -> void:
	var allowed := ["res://addons/cohors/core/spatial/picking.gd", "res://addons/cohors/core/spatial/picking_service_3d.gd"]
	var offenders: Array[String] = []
	for root: String in ["res://addons/cohors", "res://demo"]:
		_scan(root, allowed, offenders)
	assert_array(offenders).is_empty()


func _scan(dir_path: String, allowed: Array, offenders: Array[String]) -> void:
	for file in DirAccess.get_files_at(dir_path):
		var path := dir_path.path_join(file)
		if file.ends_with(".gd") and not path in allowed and FileAccess.get_file_as_string(path).contains("get_camera_3d()"):
			offenders.append(path)
	for sub in DirAccess.get_directories_at(dir_path):
		_scan(dir_path.path_join(sub), allowed, offenders)
