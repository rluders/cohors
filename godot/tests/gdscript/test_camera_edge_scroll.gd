extends GdUnitTestSuite
## #381: the 3D CameraController edge-scrolls in canvas units, so a content scale factor or stretch
## mode does not shift the edge bands. The view is 800x600 pixels; a SubViewport with a stretched 2D
## size override gives it the canvas size a Window gets from content_scale_factor (pixels / factor).

const CAMERA_RIG := "res://addons/cohors/features/camera/camera_controller.tscn"
const PIXELS := Vector2i(800, 600)
const DELTA := 0.1

var viewport: SubViewport
var rig: CameraController


func _make_view(scale_factor: float) -> void:
	viewport = SubViewport.new()
	viewport.size = PIXELS
	viewport.size_2d_override = Vector2i(Vector2(PIXELS) / scale_factor)
	viewport.size_2d_override_stretch = true
	add_child(viewport)
	rig = (load(CAMERA_RIG) as PackedScene).instantiate() as CameraController
	rig.set_process(false)
	rig.set_process_input(false)
	viewport.add_child(rig)


func after_test() -> void:
	if viewport != null:
		viewport.free()
		viewport = null
	rig = null


## Moves the mouse to `pixel` (window pixels, as the OS reports it), runs one movement step from the
## origin and returns the screen direction the rig moved in (x right, y down = world +z).
func _scroll_at(pixel: Vector2) -> Vector2:
	var motion := InputEventMouseMotion.new()
	motion.position = pixel
	motion.global_position = pixel
	viewport.push_input(motion)
	rig.position = Vector3.ZERO
	rig.rotation = Vector3.ZERO
	rig.handle_movement(DELTA)
	return Vector2(signf(rig.position.x), signf(rig.position.z))


func _assert_edges_for(scale_factor: float) -> void:
	_make_view(scale_factor)
	assert_vector(viewport.get_visible_rect().size).is_equal(Vector2(PIXELS) / scale_factor)
	assert_vector(_scroll_at(Vector2(400, 300))).override_failure_message(
		"middle scrolls at factor %s" % scale_factor).is_equal(Vector2.ZERO)
	assert_vector(_scroll_at(Vector2(2, 300))).is_equal(Vector2(-1, 0))
	assert_vector(_scroll_at(Vector2(798, 300))).is_equal(Vector2(1, 0))
	assert_vector(_scroll_at(Vector2(400, 2))).is_equal(Vector2(0, -1))
	assert_vector(_scroll_at(Vector2(400, 598))).is_equal(Vector2(0, 1))
	assert_vector(_scroll_at(Vector2(798, 598))).is_equal(Vector2(1, 1))


func test_edges_at_content_scale_half() -> void:
	_assert_edges_for(0.5)


func test_edges_at_content_scale_one() -> void:
	_assert_edges_for(1.0)


func test_edges_at_content_scale_two() -> void:
	_assert_edges_for(2.0)


func test_edge_scroll_can_be_disabled() -> void:
	_make_view(1.0)
	rig.edge_scroll_enabled = false
	assert_vector(_scroll_at(Vector2(2, 2))).is_equal(Vector2.ZERO)


func test_edge_direction_matches_the_2d_camera() -> void:
	var camera_3d := CameraController.new()
	var camera_2d := CameraController2D.new()
	camera_3d.edge_scroll_margin = 50
	camera_2d.edge_scroll_margin = 50
	for mouse: Vector2 in [Vector2(10, 10), Vector2(1, 10), Vector2(400, 300), Vector2(790, 590), Vector2(-5, 700)]:
		for size: Vector2 in [Vector2(20, 20), Vector2(800, 600)]:
			assert_vector(camera_3d.edge_direction(mouse, size)).is_equal(camera_2d.edge_direction(mouse, size))
	camera_3d.free()
	camera_2d.free()
