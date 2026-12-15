extends Node2D
## 2D sandbox root (M0-09, M1-10): bounds the camera to the ground. Selection runs through the shared
## SelectionManager, picking seam, and EntityRegistry.

@onready var ground: Node2D = $Ground
@onready var camera: CameraController2D = $Camera


func _ready() -> void:
	camera.map_bounds = ground.get_bounds()
