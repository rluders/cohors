class_name PickingService2D
extends RefCounted
## Input picking seam (C-03, M0-10) for a 2D viewport. Screen and world are related by the viewport's
## canvas transform (the active Camera2D); picking is a physics point query at the world point.
## world_to_screen and screen_to_world take Vector2 world points.

const DIMENSION := SpatialDimension.DIM_2D

var _viewport: Viewport


func _init(viewport: Viewport) -> void:
	_viewport = viewport


func get_dimension() -> int:
	return DIMENSION


func get_camera() -> Node:
	return _viewport.get_camera_2d()


## Topmost body or area at the screen point, as {collider, position}; {} when nothing is hit.
func pick(screen_position: Vector2, collision_mask: int) -> Dictionary:
	var world := screen_to_world(screen_position)
	var query := PhysicsPointQueryParameters2D.new()
	query.position = world
	query.collision_mask = collision_mask
	query.collide_with_areas = true
	var space := _viewport.world_2d.direct_space_state
	var hits := space.intersect_point(query, 1)
	if hits.is_empty():
		return {}
	return {"collider": hits[0]["collider"], "position": world}


func screen_to_world(screen_position: Vector2) -> Vector2:
	return screen_to_world_with(_viewport.get_canvas_transform(), screen_position)


func world_to_screen(world_position: Variant) -> Vector2:
	return world_to_screen_with(_viewport.get_canvas_transform(), world_position)


static func screen_to_world_with(canvas_transform: Transform2D, screen_position: Vector2) -> Vector2:
	return canvas_transform.affine_inverse() * screen_position


static func world_to_screen_with(canvas_transform: Transform2D, world_position: Vector2) -> Vector2:
	return canvas_transform * world_position
