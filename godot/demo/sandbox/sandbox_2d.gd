extends Node2D
## 2D sandbox root (M0-09): wires the camera limits to the ground. Selection and commands arrive in M1.

@onready var ground: Node2D = $Ground
@onready var camera: Camera2D = $Camera


func _ready() -> void:
	camera.set_limits(ground.get_bounds())
