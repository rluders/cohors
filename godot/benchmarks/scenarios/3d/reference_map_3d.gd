extends Node3D
## Reference map for the 3D workload (M0.5-01): flat navigation mesh with obstacle holes, box
## obstacles, a fixed camera, and the legacy demo Soldier units (NavigationAgent3D, current movement
## code, no skeletal animation).

const TEAM_MATERIAL := preload("res://demo/common/materials/team_0.tres")
const OBSTACLE_HEIGHT := 4.0
const CAMERA_POSITION := Vector3(0.0, 85.0, 55.0)


@onready var _region: NavigationRegion3D = $NavigationRegion3D
@onready var _obstacles: Node3D = $Obstacles
@onready var _units: Node3D = $Units
@onready var _camera: Camera3D = $Camera3D


func build(manifest: Dictionary) -> void:
	_region.navigation_mesh = _navigation_mesh(manifest)
	for rect in ReferenceWorkload.obstacle_rects(manifest):
		_obstacles.add_child(_obstacle(rect))
	_camera.look_at_from_position(CAMERA_POSITION, Vector3.ZERO)
	_camera.current = true


## True once the navigation map serves this map's polygons. The region can join the map one
## synchronization before its polygons do, so the map iteration alone is not enough.
func is_navigation_ready() -> bool:
	if NavigationServer3D.map_get_iteration_id(get_world_3d().navigation_map) == 0:
		return false
	var probe := Vector3(ReferenceWorkload.SPAWN_AREA[0] + 1.0, 0.0, ReferenceWorkload.SPAWN_AREA[1] + 1.0)
	return NavigationServer3D.map_get_closest_point_owner(get_world_3d().navigation_map, probe) == _region.get_rid()


func spawn(unit_scene: PackedScene, at: Vector2) -> Node:
	var unit: Node3D = unit_scene.instantiate()
	unit.position = Vector3(at.x, 0.005, at.y)
	unit.set("material", TEAM_MATERIAL)
	unit.visible = true
	_units.add_child(unit)
	return unit


## Issues the move the way the demo's CommandManager does.
func command(unit: Node, target: Vector2) -> void:
	unit._on_command_issued("move", Vector3(target.x, 0.0, target.y), {})


static func _navigation_mesh(manifest: Dictionary) -> NavigationMesh:
	var mesh := NavigationMesh.new()
	var vertices := PackedVector3Array()
	var index_of := {}
	var polygons: Array[PackedInt32Array] = []
	for cell in ReferenceWorkload.walkable_cells(manifest):
		var corners := [cell.position, Vector2(cell.end.x, cell.position.y), cell.end, Vector2(cell.position.x, cell.end.y)]
		var polygon := PackedInt32Array()
		for corner: Vector2 in corners:
			if not index_of.has(corner):
				index_of[corner] = vertices.size()
				vertices.append(Vector3(corner.x, 0.0, corner.y))
			polygon.append(index_of[corner])
		polygons.append(polygon)
	mesh.vertices = vertices
	for polygon in polygons:
		mesh.add_polygon(polygon)
	return mesh


static func _obstacle(rect: Rect2) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = Vector3(rect.get_center().x, OBSTACLE_HEIGHT / 2.0, rect.get_center().y)
	var size := Vector3(rect.size.x, OBSTACLE_HEIGHT, rect.size.y)
	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = size
	shape.shape = box_shape
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	mesh.mesh = box_mesh
	body.add_child(mesh)
	return body
