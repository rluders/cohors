class_name Picking
extends RefCounted
## Chooses the picking service for a viewport's active dimension (M0-10, C-03): a Camera3D means 3D,
## otherwise 2D. The service is a method set shared by PickingService2D and PickingService3D:
##   get_dimension() -> int
##   get_camera() -> Node
##   pick(screen_position: Vector2, collision_mask: int) -> Dictionary   {collider, position} or {}
##   screen_to_world(screen_position: Vector2) -> Variant                Vector2 (2D), Vector3 or null (3D)
##   world_to_screen(world_position: Variant) -> Vector2

const METHODS: Array[String] = ["get_dimension", "get_camera", "pick", "screen_to_world", "world_to_screen"]


static func for_viewport(viewport: Viewport) -> RefCounted:
	var camera_3d := viewport.get_camera_3d()
	if camera_3d != null:
		return PickingService3D.new(camera_3d)
	return PickingService2D.new(viewport)


static func missing_methods(service: Object) -> PackedStringArray:
	var missing: PackedStringArray = []
	for method in METHODS:
		if service == null or not service.has_method(method):
			missing.append(method)
	return missing
