class_name SpatialAdapter3D
extends RefCounted
## ISpatialAdapter (C-03) for a Node3D host. The simulation plane is the node's global (x, z);
## the height (y) belongs to the host and is never changed by the adapter.

const DIMENSION := SpatialDimension.DIM_3D

var _host: Node3D


func _init(host: Node3D) -> void:
	assert(host != null, "SpatialAdapter3D needs a Node3D host")
	_host = host


func get_dimension() -> int:
	return DIMENSION


func get_host() -> Node:
	return _host


func get_sim_position() -> Vector2:
	var position := _host.global_position
	return Vector2(position.x, position.z)


func set_sim_position(position: Vector2) -> void:
	_host.global_position = Vector3(position.x, _host.global_position.y, position.y)


func get_forward() -> Vector2:
	var facing := -_host.global_basis.z
	var planar := Vector2(facing.x, facing.z)
	if planar.is_zero_approx():
		return Vector2.ZERO
	return planar.normalized()


func apply_transform(position: Vector2, forward: Vector2) -> void:
	set_sim_position(position)
	if not forward.is_zero_approx():
		# Yaw that turns -Z towards (forward.x, forward.y) on the XZ plane; pitch and roll are kept.
		var rotation := _host.global_rotation
		rotation.y = atan2(-forward.x, -forward.y)
		_host.global_rotation = rotation
