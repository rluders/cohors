extends Camera2D
## Minimal 2D sandbox camera (M0-09): pans with the arrow keys (ui_* actions) and screen-edge
## scrolling, zooms with the shared zoom_in/zoom_out actions, and stays inside its limits.
## Demo only; the framework 2D camera arrives in M1-10.

@export var pan_speed := 900.0
@export var edge_scroll_margin := 20
@export var edge_scroll_enabled := true
@export var zoom_step := 0.15
@export var min_zoom := 0.4
@export var max_zoom := 2.5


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
	var direction := Vector2.ZERO
	if mouse_position.x < edge_scroll_margin:
		direction.x -= 1.0
	elif mouse_position.x > viewport_size.x - edge_scroll_margin:
		direction.x += 1.0
	if mouse_position.y < edge_scroll_margin:
		direction.y -= 1.0
	elif mouse_position.y > viewport_size.y - edge_scroll_margin:
		direction.y += 1.0
	return direction


## Moves the camera; zooming in slows panning so it feels the same on screen. Clamped to the limits.
func pan(direction: Vector2, delta: float) -> void:
	if direction.is_zero_approx():
		return
	position += direction.normalized() * pan_speed * delta / zoom.x
	position = position.clamp(Vector2(limit_left, limit_top), Vector2(limit_right, limit_bottom))


func zoom_by(amount: float) -> void:
	var value := clampf(zoom.x + amount, min_zoom, max_zoom)
	zoom = Vector2(value, value)


## Sets the camera limits to a world rectangle so edge scrolling stops at the map border.
func set_limits(bounds: Rect2) -> void:
	limit_left = int(bounds.position.x)
	limit_top = int(bounds.position.y)
	limit_right = int(bounds.end.x)
	limit_bottom = int(bounds.end.y)
