extends GdUnitTestSuite
## M2-02: NavmeshBackend3D and NavmeshBackend2D answer the C-07 contract over NavigationServer maps
## built here with no scene and no NavigationAgent. Layout on the ground plane (x, y/z):
##   left strip x 0..4 and right strip x 8..12, joined only by a corridor at 8..10 across the top;
##   the wall x 4..8, 0..8 is not walkable; an island x 20..24, 0..4 is not connected.

const BACKEND_3D := "res://addons/cohors/dotnet/Navigation/NavmeshBackend3D.cs"
const BACKEND_2D := "res://addons/cohors/dotnet/Navigation/NavmeshBackend2D.cs"

var maps: Array[RID] = []
var regions: Array[RID] = []


func after_test() -> void:
	for region in regions:
		if _is_3d(region):
			NavigationServer3D.free_rid(region)
		else:
			NavigationServer2D.free_rid(region)
	regions.clear()
	for map in maps:
		if _is_3d(map):
			NavigationServer3D.free_rid(map)
		else:
			NavigationServer2D.free_rid(map)
	maps.clear()


var _rids_3d := {}


func _is_3d(rid: RID) -> bool:
	return _rids_3d.has(rid.get_id())


## Rectangles (x0, y0, x1, y1) split so neighbours share whole edges.
const RECTS := [
	[0, 0, 4, 8], [0, 8, 4, 10], [4, 8, 8, 10], [8, 8, 12, 10], [8, 0, 12, 8], [20, 0, 24, 4],
]


func _profile(dimension: int) -> NavigationProfile:
	var profile := NavigationProfile.new()
	profile.dimension = dimension
	profile.agent_radius = 0.25
	profile.cell_size = 0.5
	return profile


func _map_3d() -> RID:
	var mesh := NavigationMesh.new()
	var vertices := PackedVector3Array()
	for rect: Array in RECTS:
		var base := vertices.size()
		vertices.append_array([Vector3(rect[0], 0, rect[1]), Vector3(rect[2], 0, rect[1]), Vector3(rect[2], 0, rect[3]), Vector3(rect[0], 0, rect[3])])
		mesh.add_polygon(PackedInt32Array([base + 3, base + 2, base + 1, base]))
	mesh.vertices = vertices
	var map := NavigationServer3D.map_create()
	NavigationServer3D.map_set_cell_size(map, mesh.cell_size)
	NavigationServer3D.map_set_cell_height(map, mesh.cell_height)
	NavigationServer3D.map_set_active(map, true)
	var region := NavigationServer3D.region_create()
	NavigationServer3D.region_set_navigation_mesh(region, mesh)
	NavigationServer3D.region_set_map(region, map)
	_rids_3d[map.get_id()] = true
	_rids_3d[region.get_id()] = true
	maps.append(map)
	regions.append(region)
	return map


func _map_2d() -> RID:
	var polygon := NavigationPolygon.new()
	var vertices := PackedVector2Array()
	for rect: Array in RECTS:
		var base := vertices.size()
		vertices.append_array([Vector2(rect[0], rect[1]), Vector2(rect[2], rect[1]), Vector2(rect[2], rect[3]), Vector2(rect[0], rect[3])])
		polygon.add_polygon(PackedInt32Array([base, base + 1, base + 2, base + 3]))
	polygon.vertices = vertices
	var map := NavigationServer2D.map_create()
	NavigationServer2D.map_set_cell_size(map, polygon.cell_size)
	NavigationServer2D.map_set_active(map, true)
	var region := NavigationServer2D.region_create()
	NavigationServer2D.region_set_navigation_polygon(region, polygon)
	NavigationServer2D.region_set_map(region, map)
	maps.append(map)
	regions.append(region)
	return map


func _await_sync_3d(map: RID) -> void:
	for i in 30:
		if NavigationServer3D.map_get_iteration_id(map) > 0 and NavigationServer3D.map_get_closest_point_owner(map, Vector3(2, 0, 2)).is_valid():
			return
		await get_tree().physics_frame


func _await_sync_2d(map: RID) -> void:
	for i in 30:
		if NavigationServer2D.map_get_iteration_id(map) > 0 and NavigationServer2D.map_get_closest_point_owner(map, Vector2(2, 2)).is_valid():
			return
		await get_tree().physics_frame


## Whether any segment of the path passes through the wall (x 4..8, y 0..8), sampled finely.
func _crosses_wall(points: Array) -> bool:
	var wall := Rect2(4.05, 0.0, 3.9, 7.95)
	for i in range(1, points.size()):
		for t in 20:
			if wall.has_point(points[i - 1].lerp(points[i], t / 20.0)):
				return true
	return false


func test_3d_path_goes_around_the_wall_without_an_agent() -> void:
	var map := _map_3d()
	await _await_sync_3d(map)
	var backend: Node = auto_free(load(BACKEND_3D).new())
	var nodes_before := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	assert_bool(backend.prepare(_profile(SpatialDimension.DIM_3D), map)).is_true()
	var start := Vector3(2, 0, 2)
	var goal := Vector3(10, 0, 2)
	var path: PackedVector3Array = backend.find_path(start, goal)
	assert_int(path.size()).is_greater(2)
	assert_float(path[0].distance_to(start)).is_less(0.3)
	assert_float(path[path.size() - 1].distance_to(goal)).is_less(0.3)
	var plane := Array(path).map(func(p: Vector3) -> Vector2: return Vector2(p.x, p.z))
	assert_bool(_crosses_wall(plane)).is_false()
	assert_bool(backend.is_reachable(start, goal)).is_true()
	assert_float((backend.next_path_position(start, goal) as Vector3).distance_to(start)).is_greater(0.001)
	assert_float(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)).is_equal(nodes_before)


func test_3d_isolated_target_is_unreachable() -> void:
	var map := _map_3d()
	await _await_sync_3d(map)
	var backend: Node = auto_free(load(BACKEND_3D).new())
	backend.prepare(_profile(SpatialDimension.DIM_3D), map)
	assert_array(backend.find_path(Vector3(2, 0, 2), Vector3(22, 0, 2))).is_empty()
	assert_bool(backend.is_reachable(Vector3(2, 0, 2), Vector3(22, 0, 2))).is_false()
	assert_vector(backend.next_path_position(Vector3(2, 0, 2), Vector3(22, 0, 2))).is_equal(Vector3(2, 0, 2))


func test_2d_path_goes_around_the_wall() -> void:
	var map := _map_2d()
	await _await_sync_2d(map)
	var backend: Node = auto_free(load(BACKEND_2D).new())
	assert_bool(backend.prepare(_profile(SpatialDimension.DIM_2D), map)).is_true()
	var start := Vector2(2, 2)
	var goal := Vector2(10, 2)
	var path: Variant = backend.find_path(start, goal)
	assert_int(typeof(path)).is_equal(TYPE_PACKED_VECTOR2_ARRAY)
	assert_int(path.size()).is_greater(2)
	assert_float(path[0].distance_to(start)).is_less(0.3)
	assert_float(path[path.size() - 1].distance_to(goal)).is_less(0.3)
	assert_bool(_crosses_wall(Array(path))).is_false()
	assert_array(backend.find_path(start, Vector2(22, 2))).is_empty()
	assert_bool(backend.is_reachable(start, Vector2(22, 2))).is_false()


func test_rebinding_a_changed_map_gives_a_new_revision() -> void:
	var first := _map_3d()
	await _await_sync_3d(first)
	var backend: Node = auto_free(load(BACKEND_3D).new())
	backend.prepare(_profile(SpatialDimension.DIM_3D), first)
	var revision: Variant = backend.get_revision()
	var second := _map_3d()
	await _await_sync_3d(second)
	assert_bool(backend.prepare(_profile(SpatialDimension.DIM_3D), second)).is_true()
	assert_bool(backend.get_revision() == revision).is_false()
	# A change to the bound map (a region removed) also changes the revision.
	revision = backend.get_revision()
	NavigationServer3D.region_set_map(regions[1], RID())
	for i in 3:
		await get_tree().physics_frame
	assert_bool(backend.get_revision() == revision).is_false()


func test_dimension_and_map_are_checked() -> void:
	var backend_3d: Node = auto_free(load(BACKEND_3D).new())
	var backend_2d: Node = auto_free(load(BACKEND_2D).new())
	assert_bool(backend_3d.prepare(_profile(SpatialDimension.DIM_2D), _map_3d())).is_false()
	assert_bool(backend_3d.prepare(_profile(SpatialDimension.DIM_3D), RID())).is_false()
	assert_bool(backend_2d.prepare(_profile(SpatialDimension.DIM_3D), _map_2d())).is_false()
	assert_int(backend_3d.get_dimension()).is_equal(SpatialDimension.DIM_3D)
	assert_int(backend_2d.get_dimension()).is_equal(SpatialDimension.DIM_2D)
	assert_array(NavigationBackendContract.missing_methods(backend_3d)).is_empty()
	assert_array(NavigationBackendContract.missing_methods(backend_2d)).is_empty()
