extends Node2D
## Reference map for the synthetic 2D workload (M0.5-01): the same map as the 3D workload, scaled by
## ReferenceWorkload.PIXELS_PER_METER, with its own NavigationRegion2D, box obstacles, a fixed camera,
## and the benchmark-only ReferenceActor2D.

const OBSTACLE_COLOR := Color(0.45, 0.45, 0.5)

var _scale := ReferenceWorkload.PIXELS_PER_METER

@onready var _region: NavigationRegion2D = $NavigationRegion2D
@onready var _obstacles: Node2D = $Obstacles
@onready var _units: Node2D = $Units
@onready var _camera: Camera2D = $Camera2D


func build(manifest: Dictionary) -> void:
	_scale = float(manifest.get("pixels_per_meter", ReferenceWorkload.PIXELS_PER_METER))
	_region.navigation_polygon = _navigation_polygon(manifest, _scale)
	for rect in ReferenceWorkload.obstacle_rects(manifest):
		_obstacles.add_child(_obstacle(Rect2(rect.position * _scale, rect.size * _scale)))
	_camera.position = Vector2.ZERO
	_camera.make_current()


## True once the navigation map serves this map's polygons. The region can join the map one
## synchronization before its polygons do, so the map iteration alone is not enough.
func is_navigation_ready() -> bool:
	if NavigationServer2D.map_get_iteration_id(get_world_2d().navigation_map) == 0:
		return false
	var probe := Vector2(ReferenceWorkload.SPAWN_AREA[0], ReferenceWorkload.SPAWN_AREA[1]) * _scale + Vector2.ONE * _scale
	return NavigationServer2D.map_get_closest_point_owner(get_world_2d().navigation_map, probe) == _region.get_rid()


func spawn(unit_scene: PackedScene, at: Vector2) -> Node:
	var unit: Node2D = unit_scene.instantiate()
	unit.position = at * _scale
	_units.add_child(unit)
	return unit


func command(unit: Node, target: Vector2) -> void:
	unit.command_move(target * _scale)


static func _navigation_polygon(manifest: Dictionary, scale: float) -> NavigationPolygon:
	var polygon_resource := NavigationPolygon.new()
	var vertices := PackedVector2Array()
	var index_of := {}
	var polygons: Array[PackedInt32Array] = []
	for cell in ReferenceWorkload.walkable_cells(manifest):
		var corners := [cell.position, Vector2(cell.position.x, cell.end.y), cell.end, Vector2(cell.end.x, cell.position.y)]
		var polygon := PackedInt32Array()
		for corner: Vector2 in corners:
			if not index_of.has(corner):
				index_of[corner] = vertices.size()
				vertices.append(corner * scale)
			polygon.append(index_of[corner])
		polygons.append(polygon)
	polygon_resource.vertices = vertices
	for polygon in polygons:
		polygon_resource.add_polygon(polygon)
	return polygon_resource


static func _obstacle(rect: Rect2) -> StaticBody2D:
	var body := StaticBody2D.new()
	body.position = rect.get_center()
	var shape := CollisionShape2D.new()
	var rectangle := RectangleShape2D.new()
	rectangle.size = rect.size
	shape.shape = rectangle
	body.add_child(shape)
	var visual := Polygon2D.new()
	var half := rect.size / 2.0
	visual.polygon = PackedVector2Array([-half, Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)])
	visual.color = OBSTACLE_COLOR
	body.add_child(visual)
	return body
