extends GdUnitTestSuite
## M0-09: the 2D sandbox boots headless, places its unit through the spatial adapter, and its camera
## pans and zooms with the shared input actions; the prototype 3D scene still boots.

const SANDBOX_2D := "res://demo/sandbox/sandbox_2d.tscn"
const SCENE_3D := "res://demo/game.tscn"
const SANDBOX_SCRIPTS := [
	"res://demo/sandbox/sandbox_2d.gd",
	"res://demo/sandbox/sandbox_grid_2d.gd",
	"res://demo/sandbox/sandbox_unit_2d.gd",
	"res://demo/sandbox/sandbox_camera_2d.gd",
]
const EPSILON := Vector2(0.001, 0.001)


func _boot(path: String, frames: int = 5) -> Node:
	var scene: Node = auto_free(load(path).instantiate())
	add_child(scene)
	await await_idle_frame()
	for i in frames:
		await get_tree().process_frame
	return scene


func test_sandbox_2d_boots_with_one_unit_placed_through_the_adapter() -> void:
	var sandbox := await _boot(SANDBOX_2D)
	var unit: Node2D = sandbox.get_node("Unit")
	assert_object(unit.spatial).is_instanceof(SpatialAdapter2D)
	assert_int(unit.spatial.get_dimension()).is_equal(SpatialDimension.DIM_2D)
	assert_vector(unit.spatial.get_sim_position()).is_equal_approx(Vector2(128.0, 64.0), EPSILON)
	assert_vector(unit.global_position).is_equal_approx(Vector2(128.0, 64.0), EPSILON)
	assert_vector(unit.spatial.get_forward()).is_equal_approx(Vector2(1.0, 1.0).normalized(), EPSILON)
	assert_bool(unit.is_visible_in_tree()).is_true()


func test_sandbox_2d_has_no_3d_nodes() -> void:
	var sandbox := await _boot(SANDBOX_2D, 1)
	assert_object(sandbox).is_instanceof(Node2D)
	assert_array(sandbox.find_children("*", "Node3D", true, false)).is_empty()
	for path: String in SANDBOX_SCRIPTS:
		var source := (load(path) as Script).source_code
		assert_bool(source.contains("Camera3D") or source.contains("Node3D")).override_failure_message(
			"%s mentions a 3D type" % path).is_false()


func test_camera_limits_match_the_ground() -> void:
	var sandbox := await _boot(SANDBOX_2D, 1)
	var camera: Camera2D = sandbox.get_node("Camera")
	var bounds: Rect2 = sandbox.get_node("Ground").get_bounds()
	assert_int(camera.limit_left).is_equal(int(bounds.position.x))
	assert_int(camera.limit_right).is_equal(int(bounds.end.x))
	assert_int(camera.limit_top).is_equal(int(bounds.position.y))
	assert_int(camera.limit_bottom).is_equal(int(bounds.end.y))


func test_camera_zooms_with_shared_actions() -> void:
	var sandbox := await _boot(SANDBOX_2D, 1)
	var camera: Camera2D = sandbox.get_node("Camera")
	var start := camera.zoom.x
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	assert_bool(wheel.is_action_pressed("zoom_in")).is_true()
	camera._unhandled_input(wheel)
	assert_float(camera.zoom.x).is_greater(start)
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	camera._unhandled_input(wheel)
	camera._unhandled_input(wheel)
	assert_float(camera.zoom.x).is_less(start)
	for i in 50:
		camera._unhandled_input(wheel)
	assert_float(camera.zoom.x).is_equal_approx(camera.min_zoom, 0.0001)


func test_camera_pans_and_stops_at_the_limits() -> void:
	var sandbox := await _boot(SANDBOX_2D, 1)
	var camera: Camera2D = sandbox.get_node("Camera")
	camera.edge_scroll_enabled = false
	var size := Vector2(1920.0, 1080.0)
	assert_vector(camera.edge_direction(Vector2(5.0, 540.0), size)).is_equal(Vector2(-1.0, 0.0))
	assert_vector(camera.edge_direction(Vector2(1915.0, 1075.0), size)).is_equal(Vector2(1.0, 1.0))
	assert_vector(camera.edge_direction(Vector2(960.0, 540.0), size)).is_equal(Vector2.ZERO)
	var start := camera.position
	camera.pan(Vector2.RIGHT, 0.1)
	assert_float(camera.position.x).is_greater(start.x)
	camera.pan(Vector2.RIGHT, 1000.0)
	assert_float(camera.position.x).is_equal(float(camera.limit_right))
	Input.action_press("ui_left")
	assert_vector(camera.key_direction()).is_equal(Vector2.LEFT)
	Input.action_release("ui_left")


func test_prototype_3d_scene_still_boots() -> void:
	var scene := await _boot(SCENE_3D, 3)
	assert_object(scene).is_not_null()
	assert_bool(scene.is_inside_tree()).is_true()
