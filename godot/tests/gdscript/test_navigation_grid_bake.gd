extends GdUnitTestSuite
## M2-04: the editor grid bake (NavigationGridBaker) over 2D and 3D fixture levels.

const LEVEL_3D := "res://tests/fixtures/navigation/grid_bake_level_3d.tscn"
const LEVEL_2D := "res://tests/fixtures/navigation/grid_bake_level_2d.tscn"

var _world: Node


func after_test() -> void:
	if is_instance_valid(_world):
		_world.free()


func _baker(level_path: String) -> NavigationGridBaker:
	_world = Node.new()
	get_tree().root.add_child(_world)
	var level: Node = load(level_path).instantiate()
	_world.add_child(level)
	var baker := NavigationGridBaker.new()
	_world.add_child(baker)
	baker.source_root = baker.get_path_to(level)
	baker.block_border = false
	baker.block_islands = false
	baker.agent_radius = 0.0
	return baker


func _blocked_cells(resource: Resource) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for y in resource.height_cells():
		for x in resource.width_cells():
			if resource.is_blocked(x, y):
				cells.append(Vector2i(x, y))
	return cells


func test_3d_obstacle_footprint_is_blocked_and_the_floor_is_not() -> void:
	var summary := _baker(LEVEL_3D).bake()
	assert_bool(summary["ok"]).override_failure_message(str(summary["error"])).is_true()
	assert_int(summary["dimension"]).is_equal(3)
	# The 20x20 floor sets the bounds; its top is at ground level, so it is not an obstacle.
	assert_int(summary["width"]).is_equal(20)
	assert_int(summary["height"]).is_equal(20)
	var resource: Resource = summary["resource"]
	assert_vector(resource.origin()).is_equal(Vector2(-10, -10))
	# The 2x2 box at (3, 3) covers x and z in [2, 4]: cells 12 and 13 on each axis.
	assert_array(_blocked_cells(resource)).contains_exactly_in_any_order(
		[Vector2i(12, 12), Vector2i(13, 12), Vector2i(12, 13), Vector2i(13, 13)])
	assert_vector(resource.world_to_cell(Vector2(3, 3))).is_equal(Vector2i(13, 13))
	assert_bool(resource.is_blocked(11, 12)).is_false()


func test_2d_obstacle_footprint_is_blocked() -> void:
	var baker := _baker(LEVEL_2D)
	baker.cell_size = 32.0
	baker.map_bounds = Rect2(0, 0, 320, 320)
	var summary := baker.bake()
	assert_bool(summary["ok"]).override_failure_message(str(summary["error"])).is_true()
	assert_int(summary["dimension"]).is_equal(2)
	assert_int(summary["width"]).is_equal(10)
	# The 64x64 rectangle at (96, 96) covers [64, 128]: cells 2 and 3 on each axis.
	assert_array(_blocked_cells(summary["resource"])).contains_exactly_in_any_order(
		[Vector2i(2, 2), Vector2i(3, 2), Vector2i(2, 3), Vector2i(3, 3)])


func test_baking_twice_gives_the_same_hash() -> void:
	var baker := _baker(LEVEL_3D)
	baker.agent_radius = 0.5
	baker.block_border = true
	baker.block_islands = true
	var first := baker.bake()
	var second := baker.bake()
	assert_str(first["hash"]).is_not_empty()
	assert_str(second["hash"]).is_equal(first["hash"])
	assert_int(second["blocked"]).is_equal(first["blocked"])


func test_cell_size_and_agent_radius_show_in_the_summary() -> void:
	var baker := _baker(LEVEL_3D)
	var thin := baker.bake()
	baker.agent_radius = 0.5
	var padded := baker.bake()
	# Radius 0.5 adds the ring of cells whose centres lie 0.5 from the box, minus the far corners.
	assert_int(thin["blocked"]).is_equal(4)
	assert_int(padded["blocked"]).is_equal(12)
	assert_float(padded["agent_radius"]).is_equal(0.5)
	assert_str(padded["hash"]).is_not_equal(thin["hash"])
	baker.cell_size = 0.5
	var fine := baker.bake()
	assert_int(fine["width"]).is_equal(40)
	assert_float(fine["cell_size"]).is_equal(0.5)
	assert_int(fine["memory_bytes"]).is_equal(40 * 40 * NavigationGridBaker.BYTES_PER_CELL)


func test_border_and_islands_are_blocked() -> void:
	var baker := _baker(LEVEL_3D)
	baker.block_border = true
	var summary := baker.bake()
	assert_int(summary["blocked"]).is_equal(4 + 76)
	var resource: Resource = summary["resource"]
	assert_bool(resource.is_blocked(0, 5)).is_true()
	assert_bool(resource.is_blocked(19, 19)).is_true()
	# Walls around a pocket make an island; with block_islands it is blocked too.
	var level := baker.get_node(baker.source_root)
	for wall_x in [5.5, 8.5]:
		_add_box(level, Vector3(wall_x, 1, -6), Vector3(1, 2, 5))
	for wall_z in [-8.0, -4.0]:
		_add_box(level, Vector3(7, 1, wall_z), Vector3(4, 2, 1))
	var open := baker.bake()
	baker.block_islands = true
	var closed := baker.bake()
	assert_int(closed["islands_removed"]).is_equal(4)
	assert_int(closed["blocked"]).is_equal(open["blocked"] + 4)


func test_navigation_geometry_marks_walkable_area_and_cost() -> void:
	var baker := _baker(LEVEL_3D)
	var region := NavigationRegion3D.new()
	region.travel_cost = 2.5
	var mesh := NavigationMesh.new()
	# Walkable only where x < 0.
	mesh.vertices = PackedVector3Array([Vector3(-10, 0, -10), Vector3(0, 0, -10), Vector3(0, 0, 10), Vector3(-10, 0, 10)])
	mesh.add_polygon(PackedInt32Array([0, 1, 2, 3]))
	region.navigation_mesh = mesh
	baker.get_node(baker.source_root).add_child(region)
	var summary := baker.bake()
	var resource: Resource = summary["resource"]
	assert_bool(resource.is_blocked(5, 5)).is_false()
	assert_int(resource.cost_at(5, 5)).is_equal(250)
	assert_bool(resource.is_blocked(15, 5)).is_true()
	assert_int(summary["walkable"]).is_equal(200)


func test_unsupported_geometry_warns_instead_of_leaving_a_silent_hole() -> void:
	var baker := _baker(LEVEL_3D)
	var level := baker.get_node(baker.source_root)
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = HeightMapShape3D.new()
	body.add_child(shape)
	level.add_child(body)
	var summary := baker.bake()
	assert_bool(summary["ok"]).is_true()
	var warnings: PackedStringArray = summary["warnings"]
	assert_int(warnings.size()).is_equal(1)
	assert_str(warnings[0]).contains("HeightMapShape3D")


func test_the_bake_does_not_modify_the_source_scene() -> void:
	var before := FileAccess.get_md5(LEVEL_3D)
	var baker := _baker(LEVEL_3D)
	var level := baker.get_node(baker.source_root)
	var snapshot := _snapshot(level)
	baker.agent_radius = 0.5
	baker.block_border = true
	baker.block_islands = true
	baker.bake()
	assert_str(var_to_str(_snapshot(level))).is_equal(var_to_str(snapshot))
	assert_str(FileAccess.get_md5(LEVEL_3D)).is_equal(before)


func test_the_resource_saves_and_loads_with_the_same_hash() -> void:
	var baker := _baker(LEVEL_2D)
	baker.cell_size = 32.0
	baker.map_bounds = Rect2(0, 0, 320, 320)
	baker.output_path = "user://test_navigation_grid.tres"
	var summary := baker.bake()
	assert_bool(summary["ok"]).override_failure_message(str(summary["error"])).is_true()
	var loaded: Resource = ResourceLoader.load(baker.output_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_str(loaded.content_hash()).is_equal(summary["hash"])
	assert_bool(loaded.is_blocked(2, 2)).is_true()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(baker.output_path))


func test_oversized_grids_are_refused_with_a_memory_estimate() -> void:
	var baker := _baker(LEVEL_3D)
	baker.cell_size = 0.01
	baker.max_cells = 10_000
	var summary := baker.bake()
	assert_bool(summary["ok"]).is_false()
	assert_str(summary["error"]).contains("exceeds max_cells")
	assert_int(summary["memory_bytes"]).is_equal(summary["cells"] * NavigationGridBaker.BYTES_PER_CELL)
	assert_int(summary["cells"]).is_greater(10_000)


func _add_box(parent: Node, at: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = at
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	parent.add_child(body)


func _snapshot(node: Node) -> Array:
	var out := [node.get_path(), node.get("transform"), node.get_child_count()]
	for child in node.get_children():
		out.append(_snapshot(child))
	return out
