class_name SpatialAdapter2D
extends RefCounted
## ISpatialAdapter (C-03) for a Node2D host. The simulation plane is the node's global (x, y).

const DIMENSION := SpatialDimension.DIM_2D

var _host: Node2D


func _init(host: Node2D) -> void:
	assert(host != null, "SpatialAdapter2D needs a Node2D host")
	_host = host


func get_dimension() -> int:
	return DIMENSION


func get_host() -> Node:
	return _host


func get_sim_position() -> Vector2:
	return _host.global_position


func set_sim_position(position: Vector2) -> void:
	_host.global_position = position


## Always defined in 2D: the facing comes from the global rotation, so scale never affects it.
func get_forward() -> Vector2:
	return Vector2.from_angle(_host.global_rotation)


func apply_transform(position: Vector2, forward: Vector2) -> void:
	set_sim_position(position)
	if not forward.is_zero_approx():
		_host.global_rotation = forward.angle()
