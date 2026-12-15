extends GdUnitTestSuite
## M2-06: GridNavigationBackend answers C-07 over a baked grid, and its paths are as valid as the
## navmesh backend's on a map where both apply (the M2-02 layout: two strips joined across the top,
## a wall between them, and an isolated island).

const GRID_BACKEND := "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"
const NAVMESH_BACKEND := "res://addons/cohors/dotnet/Navigation/NavmeshBackend3D.cs"
const RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"
const RECTS := [
	[0, 0, 4, 8], [0, 8, 4, 10], [4, 8, 8, 10], [8, 8, 12, 10], [8, 0, 12, 8], [20, 0, 24, 4],
]

var _world: Node
var _map := RID()
var _region := RID()


func after_test() -> void:
	if is_instance_valid(_world):
		_world.free()
	if _region.is_valid():
		NavigationServer3D.free_rid(_region)
		_region = RID()
	if _map.is_valid():
		NavigationServer3D.free_rid(_map)
		_map = RID()


func _mesh() -> NavigationMesh:
	var mesh := NavigationMesh.new()
	var vertices := PackedVector3Array()
	for rect: Array in RECTS:
		var base := vertices.size()
		vertices.append_array([Vector3(rect[0], 0, rect[1]), Vector3(rect[2], 0, rect[1]), Vector3(rect[2], 0, rect[3]), Vector3(rect[0], 0, rect[3])])
		mesh.add_polygon(PackedInt32Array([base + 3, base + 2, base + 1, base]))
	mesh.vertices = vertices
	return mesh


func _profile(policy: NavigationProfile.DiagonalPolicy = NavigationProfile.DiagonalPolicy.NO_CORNER_CUTTING) -> NavigationProfile:
	var profile := NavigationProfile.new()
	profile.dimension = SpatialDimension.DIM_3D
	profile.agent_radius = 0.25
	profile.cell_size = 0.5
	profile.diagonal_policy = policy
	return profile


## A grid baked from the same navigation mesh: 0.5 cells, no radius, no border, no island removal.
func _grid() -> Resource:
	_world = Node3D.new()
	get_tree().root.add_child(_world)
	var region := NavigationRegion3D.new()
	region.navigation_mesh = _mesh()
	_world.add_child(region)
	var baker := NavigationGridBaker.new()
	_world.add_child(baker)
	baker.source_root = baker.get_path_to(_world)
	baker.cell_size = 0.5
	baker.agent_radius = 0.0
	baker.block_border = false
	baker.block_islands = false
	var summary := baker.bake()
	assert_bool(summary["ok"]).override_failure_message(str(summary["error"])).is_true()
	return summary["resource"]


func _grid_backend(grid: Resource) -> Node:
	var backend: Node = load(GRID_BACKEND).new()
	backend.set("Grid", grid)
	_world.add_child(backend)
	assert_bool(backend.prepare(_profile(), RID())).is_true()
	return backend


func _navmesh_map() -> RID:
	_map = NavigationServer3D.map_create()
	var mesh := _mesh()
	NavigationServer3D.map_set_cell_size(_map, mesh.cell_size)
	NavigationServer3D.map_set_cell_height(_map, mesh.cell_height)
	NavigationServer3D.map_set_active(_map, true)
	_region = NavigationServer3D.region_create()
	NavigationServer3D.region_set_navigation_mesh(_region, mesh)
	NavigationServer3D.region_set_map(_region, _map)
	return _map


func _crosses_wall(path: PackedVector3Array) -> bool:
	var wall := Rect2(4.05, 0.0, 3.9, 7.95)
	for i in range(1, path.size()):
		for t in 20:
			var p := path[i - 1].lerp(path[i], t / 20.0)
			if wall.has_point(Vector2(p.x, p.z)):
				return true
	return false


func _length(path: PackedVector3Array) -> float:
	var total := 0.0
	for i in range(1, path.size()):
		total += path[i - 1].distance_to(path[i])
	return total


func test_backend_implements_the_contract() -> void:
	var backend := _grid_backend(_grid())
	assert_array(NavigationBackendContract.missing_methods(backend)).is_empty()
	assert_int(backend.get_dimension()).is_equal(3)


func test_grid_path_is_as_valid_as_the_navmesh_path() -> void:
	var grid_backend := _grid_backend(_grid())
	var map := _navmesh_map()
	for i in 30:
		if NavigationServer3D.map_get_iteration_id(map) > 0 and NavigationServer3D.map_get_closest_point_owner(map, Vector3(2, 0, 2)).is_valid():
			break
		await get_tree().physics_frame
	var navmesh_backend: Node = auto_free(load(NAVMESH_BACKEND).new())
	assert_bool(navmesh_backend.prepare(_profile(), map)).is_true()
	var start := Vector3(2, 0, 2)
	var goal := Vector3(10, 0, 2)
	var grid_path: PackedVector3Array = grid_backend.find_path(start, goal)
	var mesh_path: PackedVector3Array = navmesh_backend.find_path(start, goal)
	assert_int(grid_path.size()).is_greater(2)
	assert_int(mesh_path.size()).is_greater(2)
	assert_vector(grid_path[0]).is_equal(start)
	assert_vector(grid_path[grid_path.size() - 1]).is_equal(goal)
	assert_bool(_crosses_wall(grid_path)).is_false()
	assert_bool(_crosses_wall(mesh_path)).is_false()
	# The grid path follows cell centres, so it is longer than the navmesh's string-pulled path, but
	# not by much: both go up the strip, across the top, and down.
	assert_float(_length(grid_path)).is_between(_length(mesh_path) * 0.99, _length(mesh_path) * 1.25)
	# The island is unreachable for both.
	assert_bool(grid_backend.is_reachable(start, Vector3(22, 0, 2))).is_false()
	assert_bool(navmesh_backend.is_reachable(start, Vector3(22, 0, 2))).is_false()
	assert_str(grid_backend.get_last_query()["status"]).is_equal("Unreachable")


func test_runtime_obstacles_change_the_path_and_the_revision() -> void:
	var grid := _grid()
	var runtime: Node = load(RUNTIME).new()
	runtime.set("Grid", grid)
	_world.add_child(runtime)
	var backend := _grid_backend(grid)
	backend.set("Runtime", runtime)
	var start := Vector3(2, 0, 2)
	var goal := Vector3(10, 0, 2)
	assert_bool(backend.is_reachable(start, goal)).is_true()
	var revision: int = backend.get_revision()
	# Block the top corridor: the strips are no longer connected.
	runtime.set_area_blocked(Rect2(4, 8, 4, 2), true)
	assert_int(backend.get_revision()).is_greater(revision)
	assert_bool(backend.is_reachable(start, goal)).is_false()


func test_paths_are_deterministic_and_report_diagnostics() -> void:
	var backend := _grid_backend(_grid())
	var first: PackedVector3Array = backend.find_path(Vector3(1, 0, 1), Vector3(11, 0, 1))
	for i in 3:
		assert_array(backend.find_path(Vector3(1, 0, 1), Vector3(11, 0, 1))).is_equal(first)
	var query: Dictionary = backend.get_last_query()
	assert_str(query["status"]).is_equal("Found")
	assert_int(query["expanded"]).is_greater(0)
	assert_int(query["cells"]).is_equal(first.size())
