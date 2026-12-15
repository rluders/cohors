class_name CameraController2D
extends Camera2D
## 2D RTS camera (M1-10): pans with the arrow keys (ui_* actions) and screen-edge scrolling, zooms with
## zoom_in/zoom_out, and stays inside map_bounds. Same input actions as the 3D CameraController; a 2D
## camera does not rotate. Projection is the viewport's canvas transform (see PickingService2D).

@export var pan_speed := 900.0
## Edge-scroll band in pixels; clamped to a quarter of the smaller viewport side so tiny windows
## still have a neutral middle.
@export var edge_scroll_margin := 20
@export var edge_scroll_enabled := true
@export var zoom_step := 0.15
@export var min_zoom := 0.4
@export var max_zoom := 2.5
## The world rectangle the camera centre stays inside; empty means unbounded.
@export var map_bounds := Rect2():
	set(value):
		map_bounds = value
		_apply_limits()


func _ready() -> void:
	_apply_limits()


func _process(delta: float) -> void:
	var direction := key_direction()
	if edge_scroll_enabled and get_window().has_focus():
		direction += edge_direction(get_viewport().get_mouse_position(), get_viewport_rect().size)
	pan(direction, delta)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("zoom_in"):
		zoom_by(zoom_step)
	elif event.is_action_pressed("zoom_out"):
		zoom_by(-zoom_step)


func key_direction() -> Vector2:
	return Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")


## Direction to scroll for a mouse position near the viewport edges; zero in the middle.
func edge_direction(mouse_position: Vector2, viewport_size: Vector2) -> Vector2:
	var margin := minf(edge_scroll_margin, minf(viewport_size.x, viewport_size.y) / 4.0)
	var direction := Vector2.ZERO
	if mouse_position.x < margin:
		direction.x -= 1.0
	elif mouse_position.x > viewport_size.x - margin:
		direction.x += 1.0
	if mouse_position.y < margin:
		direction.y -= 1.0
	elif mouse_position.y > viewport_size.y - margin:
		direction.y += 1.0
	return direction


## Moves the camera; zooming in slows panning so it feels the same on screen. Clamped to map_bounds.
func pan(direction: Vector2, delta: float) -> void:
	if direction.is_zero_approx():
		return
	position = clamp_to_bounds(position + direction.normalized() * pan_speed * delta / zoom.x)


func zoom_by(amount: float) -> void:
	var value := clampf(zoom.x + amount, min_zoom, max_zoom)
	zoom = Vector2(value, value)


func clamp_to_bounds(point: Vector2) -> Vector2:
	if not map_bounds.has_area():
		return point
	return point.clamp(map_bounds.position, map_bounds.end)


func _apply_limits() -> void:
	if not map_bounds.has_area():
		return
	limit_left = int(map_bounds.position.x)
	limit_top = int(map_bounds.position.y)
	limit_right = int(map_bounds.end.x)
	limit_bottom = int(map_bounds.end.y)
	if is_inside_tree():
		position = clamp_to_bounds(position)
