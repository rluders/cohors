@tool
@icon("res://addons/cohors/icons/camera.svg")
extends Node3D
class_name CameraController
## The 3D RTS camera rig: pan, edge scroll, zoom, rotate, and bounds, driven by the `zoom_in`, `zoom_out`,
## and `camera_rotate` input actions. CameraController2D is the 2D counterpart.

@export var camera: Camera3D
@export var move_speed: float = 7.0  # Adjusted for smoother movement
## Zoom is in the unit of the camera's projection: `fov` in degrees for a perspective camera, `size`
## in world units (the view's height) for an orthographic or frustum one. zoom_speed is one step,
## min_zoom and max_zoom the limits, all in that unit.
@export var zoom_speed: float = 1.5
@export var min_zoom: float = 5.0
@export var max_zoom: float = 20.0
@export var rotation_sensitivity: float = 0.1  # Reduced for finer control
## Edge-scroll band in canvas units; clamped to a quarter of the smaller viewport side so tiny
## windows still have a neutral middle.
@export var edge_scroll_margin: int = 20
@export var edge_scroll_enabled: bool = true
@export var tween_duration: float = 0.5
@export var map_bounds: Rect2 = Rect2(-100, -100, 200, 200)  # Define map bounds in world space

var current_zoom: float = 20.0
var rotating: bool = false
var last_mouse_position: Vector2
var window_focused: bool = true
var _zoom_tween: Tween

func _ready() -> void:
	if NodeWarnings.idle_in_editor(self):
		return
	# Ensure the camera exists
	if not camera:
		camera = $Camera3D

	current_zoom = clampf(current_zoom, min_zoom, max_zoom)
	camera.set(zoom_property(), current_zoom)

	# Update window focus status based on mouse enter and exit events
	var window: Window = get_tree().root.get_window()
	window.mouse_entered.connect(func(): window_focused = true)
	window.mouse_exited.connect(func(): window_focused = false)

## The scene tree warnings (#398): the camera it moves.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if camera == null and not get_node_or_null(^"Camera3D") is Camera3D:
		warnings.append("camera is empty and there is no Camera3D child: nothing moves. Assign the camera, or add a Camera3D child.")
	return warnings


func _process(delta: float) -> void:
	if not window_focused:
		return  # Skip updates if the window is not focused

	handle_movement(delta)
	handle_zoom(delta)

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("camera_rotate"):
		rotating = true
		last_mouse_position = event.position
	elif event.is_action_released("camera_rotate"):
		rotating = false

	if event is InputEventMouseMotion and rotating:
		handle_mouse_rotation(event.relative)

# --- Movement ---
func handle_movement(delta: float) -> void:
	var move_vec = Vector3()

	# WASD/Arrow key movement
	if Input.is_action_pressed("ui_up"):
		move_vec.z -= 1
	if Input.is_action_pressed("ui_down"):
		move_vec.z += 1
	if Input.is_action_pressed("ui_left"):
		move_vec.x -= 1
	if Input.is_action_pressed("ui_right"):
		move_vec.x += 1

	# Edge scrolling: mouse and size both in canvas units (#381), screen y maps to world z.
	if edge_scroll_enabled:
		var edge := edge_direction(get_viewport().get_mouse_position(), get_viewport().get_visible_rect().size)
		move_vec.x += edge.x
		move_vec.z += edge.y

	# Normalize and apply movement vector
	if move_vec != Vector3.ZERO:
		move_vec = move_vec.normalized() * move_speed * delta
		move_vec = move_vec.rotated(Vector3.UP, rotation.y)
		position += move_vec
		clamp_to_map_bounds()

## Direction to scroll for a mouse position near the viewport edges; zero in the middle. Both values
## are in canvas units (see CameraEdgeScroll); y is screen-down, which handle_movement maps to +z.
func edge_direction(mouse_position: Vector2, viewport_size: Vector2) -> Vector2:
	return CameraEdgeScroll.direction(mouse_position, viewport_size, edge_scroll_margin)


func clamp_to_map_bounds() -> void:
	var pos = position
	pos.x = clamp(pos.x, map_bounds.position.x, map_bounds.position.x + map_bounds.size.x)
	pos.z = clamp(pos.z, map_bounds.position.y, map_bounds.position.y + map_bounds.size.y)
	position = pos

# --- Zoom ---
func handle_zoom(delta: float) -> void:
	if Input.is_action_just_pressed("zoom_in"):
		zoom_to(current_zoom - zoom_speed)
	elif Input.is_action_just_pressed("zoom_out"):
		zoom_to(current_zoom + zoom_speed)

## Animates the camera's zoom property (see zoom_property) to `target_zoom`, clamped to
## min_zoom..max_zoom. A zoom still running is ended first, so quick steps add up.
func zoom_to(target_zoom: float) -> void:
	target_zoom = clampf(target_zoom, min_zoom, max_zoom)
	if _zoom_tween != null and _zoom_tween.is_valid():
		_zoom_tween.kill()
	_zoom_tween = create_tween()
	_zoom_tween.tween_property(camera, NodePath(zoom_property()), target_zoom, tween_duration)
	current_zoom = target_zoom


## The Camera3D property zoom changes: `fov` with a perspective projection, `size` otherwise.
func zoom_property() -> StringName:
	return &"fov" if camera.projection == Camera3D.PROJECTION_PERSPECTIVE else &"size"

# --- Rotation ---
func handle_mouse_rotation(mouse_delta: Vector2) -> void:
	# Rotate only the Y-axis of the gimbal (this node)
	rotate_y(-mouse_delta.x * rotation_sensitivity)

# Smooth transition to a specific position
func move_to_position(target_position: Vector3) -> void:
	var tween = get_tree().create_tween()
	tween.tween_property(self, "position", target_position, tween_duration)


## Moves the rig (through move_to_position) so the centre of the view lands on `point`: the rig keeps
## its height and shifts across the ground by how far `point` is from where the camera now looks.
func center_on(point: Vector3) -> void:
	move_to_position(centering_position(point))


## The rig position (local, like `position`) that puts `point` at the centre of the view: where the
## camera's forward ray meets the horizontal plane through `point`, moved onto `point`.
func centering_position(point: Vector3) -> Vector3:
	var look := global_position
	if camera != null:
		var forward := -camera.global_basis.z
		if absf(forward.y) > 0.0001:
			look = camera.global_position + forward * ((point.y - camera.global_position.y) / forward.y)
	var target := global_position + Vector3(point.x - look.x, 0.0, point.z - look.z)
	var parent := get_parent() as Node3D
	return parent.to_local(target) if parent != null else target
