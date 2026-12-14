extends Node2D
## One simple 2D unit for the sandbox (M0-09). Its position and facing are set only through the
## spatial adapter (C-03), the same calling code a 3D unit uses. Demo only.

@export var start_position := Vector2.ZERO
@export var start_facing := Vector2.RIGHT
@export var radius := 24.0
@export var color := Color(0.85, 0.3, 0.25)

var spatial: SpatialAdapter2D


func _ready() -> void:
	spatial = SpatialAdapter2D.new(self)
	spatial.apply_transform(start_position, start_facing)


func _draw() -> void:
	draw_circle(Vector2.ZERO, radius, color)
	draw_line(Vector2.ZERO, Vector2(radius * 1.5, 0.0), Color.WHITE, 3.0)
