class_name PickingService3D
extends RefCounted
## Input picking seam (C-03, M0-10) for a 3D viewport with a Camera3D. pick() casts the camera ray
## against physics; screen_to_world() intersects the ray with the horizontal ground plane at
## ground_height (the defined picking rule when no collider is needed). World points are Vector3.

const DIMENSION := SpatialDimension.DIM_3D

var ray_length := 1000.0
var ground_height := 0.0

var _camera: Camera3D


func _init(camera: Camera3D) -> void:
	_camera = camera


func get_dimension() -> int:
	return DIMENSION


func get_camera() -> Node:
	return _camera


## First hit along the camera ray, as returned by intersect_ray ({collider, position, ...}); {} if none.
func pick(screen_position: Vector2, collision_mask: int) -> Dictionary:
	var from := _camera.project_ray_origin(screen_position)
	var query := PhysicsRayQueryParameters3D.create(
		from, from + _camera.project_ray_normal(screen_position) * ray_length, collision_mask)
	return _camera.get_world_3d().direct_space_state.intersect_ray(query)


## Point on the ground plane under the screen point, or null when the ray never reaches it.
func screen_to_world(screen_position: Vector2) -> Variant:
	var plane := Plane(Vector3.UP, ground_height)
	return plane.intersects_ray(_camera.project_ray_origin(screen_position), _camera.project_ray_normal(screen_position))


func world_to_screen(world_position: Variant) -> Vector2:
	return _camera.unproject_position(world_position)
