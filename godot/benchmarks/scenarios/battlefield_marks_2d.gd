extends "res://benchmarks/scenarios/battlefield_marks_3d.gd"
## Battlefield marks benchmark, 2D (#377): the same workload as battlefield_marks_3d through
## BattlefieldMarks2D (Sprite2D pieces and marks, drawn at 8 px per world unit). Local only.


class Wreck2D extends Node2D:
	var team := 1
	var debris_profile: DebrisProfile


func get_id() -> String:
	return "battlefield_marks_2d"


func get_dimension() -> String:
	return "2d"


func _setup_view(root: Node) -> void:
	var camera := Camera2D.new()
	camera.position = Vector2(MAP_SIZE, MAP_SIZE) * 4.0
	root.add_child(camera)


func _make_presenter() -> Node:
	var marks := BattlefieldMarks2D.new()
	marks.effect_scale = 8.0
	return marks


func _make_entity(at: Vector3) -> Node:
	var wreck := Wreck2D.new()
	wreck.position = Vector2(at.x, at.z)
	return wreck
