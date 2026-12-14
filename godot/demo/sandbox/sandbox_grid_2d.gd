extends Node2D
## Draws the 2D sandbox ground: a filled rectangle with a grid (M0-09). Demo only.

@export var size := Vector2(2048.0, 2048.0)
@export var cell := 128.0
@export var ground_color := Color(0.16, 0.22, 0.16)
@export var line_color := Color(0.3, 0.4, 0.3)


func get_bounds() -> Rect2:
	return Rect2(-size / 2.0, size)


func _draw() -> void:
	var bounds := get_bounds()
	draw_rect(bounds, ground_color)
	var x := bounds.position.x
	while x <= bounds.end.x:
		draw_line(Vector2(x, bounds.position.y), Vector2(x, bounds.end.y), line_color)
		x += cell
	var y := bounds.position.y
	while y <= bounds.end.y:
		draw_line(Vector2(bounds.position.x, y), Vector2(bounds.end.x, y), line_color)
		y += cell
