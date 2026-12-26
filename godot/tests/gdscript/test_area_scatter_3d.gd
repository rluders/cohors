extends GdUnitTestSuite
## #379: AreaScatter3D scatters seeded MultiMesh ground cover over an area.

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"

var _world: Node3D
var _mesh_a: Mesh
var _mesh_b: Mesh


func before_test() -> void:
	_world = Node3D.new()
	get_tree().root.add_child(_world)
	_mesh_a = BoxMesh.new()
	_mesh_b = SphereMesh.new()


func after_test() -> void:
	if is_instance_valid(_world):
		_world.free()


func _layer(density := 1.0, layer_seed := 7) -> AreaScatterLayer:
	var layer := AreaScatterLayer.new()
	layer.meshes = [_mesh_a]
	layer.density = density
	layer.random_seed = layer_seed
	return layer


# A 20 x 20 m AreaScatter3D at the origin with one layer, configured by `setup` before it enters the
# tree (so _ready generates once with the final settings).
func _scatter(setup := Callable(), layer := _layer()) -> AreaScatter3D:
	var scatter := AreaScatter3D.new()
	scatter.layers = [layer]
	if setup.is_valid():
		setup.call(scatter)
	_world.add_child(scatter)
	return scatter


func _points(scatter: AreaScatter3D) -> Array[Vector2]:
	var points: Array[Vector2] = []
	for t in scatter.instance_transforms():
		points.append(Vector2(t.origin.x, t.origin.z))
	return points


# A grid of 20 x 20 one-metre cells from (-10, -10); the cells with x < 0 are blocked.
func _grid() -> Resource:
	var count := 20 * 20
	var cost := PackedInt32Array()
	cost.resize(count)
	cost.fill(100)
	var elevation := PackedFloat32Array()
	elevation.resize(count)
	var blocked := PackedByteArray()
	blocked.resize(count)
	for y in 20:
		for x in 10:
			blocked[y * 20 + x] = 1
	var grid: Resource = load(GRID_RESOURCE).new()
	assert_str(grid.set_cells(20, 20, 1.0, 8, Vector2(-10, -10), cost, elevation, blocked)).is_empty()
	return grid


func test_same_settings_and_seed_give_the_same_instances() -> void:
	var first := _scatter(func(s: AreaScatter3D) -> void: s.layers[0].random_scale = Vector2(0.5, 2.0))
	var second := _scatter(func(s: AreaScatter3D) -> void: s.layers[0].random_scale = Vector2(0.5, 2.0))
	assert_int(first.instance_count()).is_equal(400)
	assert_array(second.instance_transforms()).is_equal(first.instance_transforms())
	assert_int(first.regenerate()).is_equal(400)
	assert_array(first.instance_transforms()).is_equal(second.instance_transforms())
	var other := _scatter(Callable(), _layer(1.0, 8))
	assert_array(other.instance_transforms()).is_not_equal(first.instance_transforms())


func test_density_and_random_ranges_shape_every_instance() -> void:
	var layer := _layer(1.0)
	layer.random_yaw = 30.0
	layer.random_scale = Vector2(0.5, 1.5)
	var scatter := _scatter(Callable(), layer)
	# 1 candidate per square metre over 400 m², no mask or spacing: every candidate is kept.
	assert_int(scatter.instance_count()).is_equal(400)
	for t in scatter.instance_transforms():
		var s := t.basis.get_scale().x
		assert_float(s).is_between(0.5 - 0.0001, 1.5 + 0.0001)
		assert_float(absf(rad_to_deg(t.basis.get_euler().y))).is_less_equal(30.0 + 0.01)
		assert_bool(Rect2(-10, -10, 20, 20).has_point(Vector2(t.origin.x, t.origin.z))).is_true()


func test_min_spacing_keeps_instances_apart() -> void:
	var layer := _layer(4.0)
	layer.min_spacing = 1.5
	var scatter := _scatter(Callable(), layer)
	var points := _points(scatter)
	assert_int(points.size()).is_greater(50)
	assert_int(points.size()).is_less(1600)
	for i in points.size():
		for j in range(i + 1, points.size()):
			if points[i].distance_to(points[j]) < 1.5:
				fail("instances %s and %s are closer than 1.5 m" % [points[i], points[j]])
				return


func test_mask_texture_keeps_instances_where_it_reaches_the_threshold() -> void:
	# Left half black, right half white, stretched over the 20 x 20 m area.
	var image := Image.create(2, 1, false, Image.FORMAT_RGB8)
	image.set_pixel(0, 0, Color.BLACK)
	image.set_pixel(1, 0, Color.WHITE)
	var layer := _layer(1.0)
	layer.mask_texture = ImageTexture.create_from_image(image)
	layer.mask_threshold = 0.5
	var scatter := _scatter(Callable(), layer)
	assert_int(scatter.instance_count()).is_between(150, 250)
	for point in _points(scatter):
		assert_float(point.x).is_greater_equal(0.0)


func test_exclusions_grown_by_the_margin_stay_empty() -> void:
	var scatter := _scatter(func(s: AreaScatter3D) -> void:
		s.exclusion_rects = [Rect2(-10, -10, 6, 6)]
		s.exclusion_circles = PackedVector3Array([Vector3(4, 4, 2)])
		s.exclusion_margin = 1.0, _layer(2.0))
	assert_int(scatter.instance_count()).is_greater(500)
	for point in _points(scatter):
		assert_bool(Rect2(-11, -11, 8, 8).has_point(point)).override_failure_message(
			"%s is inside the grown rectangle" % point).is_false()
		assert_float(point.distance_to(Vector2(4, 4))).is_greater_equal(3.0)
	assert_bool(scatter.is_excluded(Vector2(-3.5, -3.5))).is_true()
	assert_bool(scatter.is_excluded(Vector2(6.9, 4))).is_true()
	assert_bool(scatter.is_excluded(Vector2(0, 0))).is_false()


func test_polygon_area_places_only_inside_the_polygon() -> void:
	var triangle := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(0, 10)])
	var scatter := _scatter(func(s: AreaScatter3D) -> void:
		s.shape = AreaScatter3D.AreaShape.POLYGON
		s.polygon = triangle, _layer(2.0))
	assert_object(scatter.area_bounds()).is_equal(Rect2(0, 0, 10, 10))
	assert_int(scatter.instance_count()).is_between(70, 130)  # about 2 per m² over 50 m²
	for point in _points(scatter):
		assert_bool(Geometry2D.is_point_in_polygon(point, triangle)).is_true()


func test_navigation_filter_uses_walkable_or_blocked_cells() -> void:
	var grid := _grid()
	var walkable := _layer(1.0)
	walkable.navigation_filter = AreaScatterLayer.NavigationFilter.WALKABLE
	var blocked := _layer(1.0, 9)
	blocked.navigation_filter = AreaScatterLayer.NavigationFilter.BLOCKED
	var grass := _scatter(func(s: AreaScatter3D) -> void: s.navigation_grid = grid, walkable)
	var rocks := _scatter(func(s: AreaScatter3D) -> void: s.navigation_grid = grid, blocked)
	assert_int(grass.instance_count()).is_between(150, 250)
	assert_int(rocks.instance_count()).is_between(150, 250)
	for point in _points(grass):
		assert_float(point.x).is_greater_equal(0.0)
	for point in _points(rocks):
		assert_float(point.x).is_less(0.0)
	# Cells are read in world space: moved 10 m along +X, the whole area lies on walkable cells or
	# outside the grid, and cells outside the grid never pass a filter.
	rocks.position = Vector3(10, 0, 0)
	assert_int(rocks.regenerate()).is_equal(0)
	grass.position = Vector3(10, 0, 0)
	assert_int(grass.regenerate()).is_between(150, 250)


func test_navigation_filter_reads_the_live_runtime_and_needs_a_grid() -> void:
	var runtime: Node = load(RUNTIME).new()
	runtime.set("Grid", _grid())
	_world.add_child(runtime)
	runtime.set_area_blocked(Rect2(0, -10, 10, 20), true)  # every cell is blocked now
	var layer := _layer(1.0)
	layer.navigation_filter = AreaScatterLayer.NavigationFilter.WALKABLE
	var scatter := _scatter(Callable(), layer)
	assert_int(scatter.instance_count()).is_equal(0)
	assert_bool(scatter._get_configuration_warnings().is_empty()).is_false()
	scatter.navigation_runtime_path = scatter.get_path_to(runtime)
	assert_int(scatter.regenerate()).is_equal(0)
	runtime.set_area_blocked(Rect2(5, -10, 5, 20), false)
	assert_int(scatter.regenerate()).is_between(50, 150)
	for point in _points(scatter):
		assert_float(point.x).is_greater_equal(5.0)


func test_a_grid_that_arrives_after_ready_regenerates_once() -> void:
	# #440: a runtime that gets its Grid late, and a grid resource filled late, fill the layer without a
	# manual regenerate(); later cell changes do not regenerate (clear_area() is for that).
	var runtime: Node = load(RUNTIME).new()
	_world.add_child(runtime)
	var layer := _layer(1.0)
	layer.navigation_filter = AreaScatterLayer.NavigationFilter.WALKABLE
	var from_runtime := _scatter(func(s: AreaScatter3D) -> void:
		s.navigation_runtime_path = NodePath("../" + runtime.name), layer)
	var blocked := _layer(1.0, 9)
	blocked.navigation_filter = AreaScatterLayer.NavigationFilter.BLOCKED
	var empty_grid: Resource = load(GRID_RESOURCE).new()
	var from_grid := _scatter(func(s: AreaScatter3D) -> void: s.navigation_grid = empty_grid, blocked)
	await get_tree().process_frame
	assert_int(from_runtime.instance_count()).is_equal(0)
	assert_int(from_grid.instance_count()).is_equal(0)
	var generations := {from_runtime: 0, from_grid: 0}
	for scatter: AreaScatter3D in generations:
		scatter.generated.connect(func(_count: int, _capped: bool) -> void: generations[scatter] += 1)
	runtime.set("Grid", _grid())
	var filled: Resource = _grid()
	empty_grid.Data = filled.Data
	await get_tree().process_frame
	await get_tree().process_frame
	assert_int(from_runtime.instance_count()).is_between(150, 250)
	assert_int(from_grid.instance_count()).is_between(150, 250)
	for point in _points(from_grid):
		assert_float(point.x).is_less(0.0)
	assert_dict(generations).is_equal({from_runtime: 1, from_grid: 1})
	var count := from_runtime.instance_count()
	runtime.set_area_blocked(Rect2(0, -10, 10, 20), true)
	empty_grid.Data = PackedByteArray()
	empty_grid.Data = filled.Data
	await get_tree().process_frame
	await get_tree().process_frame
	assert_dict(generations).is_equal({from_runtime: 1, from_grid: 1})
	assert_int(from_runtime.instance_count()).is_equal(count)


func test_the_late_regeneration_keeps_what_clear_area_removed() -> void:
	# #440 review: a game clears cover under its first buildings before it fills the grid; the automatic
	# regeneration when the grid arrives must not bring that cover back, in any layer.
	var runtime: Node = load(RUNTIME).new()
	_world.add_child(runtime)
	var walkable := _layer(1.0, 11)
	walkable.navigation_filter = AreaScatterLayer.NavigationFilter.WALKABLE
	var scatter := _scatter(func(s: AreaScatter3D) -> void:
		s.navigation_runtime_path = NodePath("../" + runtime.name)
		s.layers = [_layer(1.0), walkable])
	await get_tree().process_frame
	var cleared := Rect2(2, -5, 6, 10)
	assert_int(scatter.clear_area(cleared)).is_greater(0)
	var reported := [-1]
	scatter.generated.connect(func(placed: int, _capped: bool) -> void: reported[0] = placed)
	runtime.set("Grid", _grid())
	await get_tree().process_frame
	await get_tree().process_frame
	# One automatic regeneration, and it reports the count after clearing again.
	assert_int(reported[0]).is_equal(scatter.instance_count())
	var walkable_points := 0
	for point in _points(scatter):
		assert_bool(cleared.has_point(point)).override_failure_message("instance back at %s" % point).is_false()
		if point.x >= 0.0:
			walkable_points += 1
	assert_int(walkable_points).is_greater(0)
	# A manual regeneration brings everything back, as documented.
	scatter.regenerate()
	assert_bool(_points(scatter).any(func(point: Vector2) -> bool: return cleared.has_point(point))).is_true()


func test_a_setting_change_while_waiting_for_the_grid_keeps_the_cleared_area() -> void:
	# #472 review: a queued regeneration while the grid is still missing (a setting change or a move)
	# must not drop what clear_area() removed, so the late-grid regeneration clears it again.
	var runtime: Node = load(RUNTIME).new()
	_world.add_child(runtime)
	var walkable := _layer(1.0, 11)
	walkable.navigation_filter = AreaScatterLayer.NavigationFilter.WALKABLE
	var scatter := _scatter(func(s: AreaScatter3D) -> void:
		s.navigation_runtime_path = NodePath("../" + runtime.name)
		s.layers = [_layer(1.0), walkable])
	await get_tree().process_frame
	var cleared := Rect2(2, -5, 6, 10)
	assert_int(scatter.clear_area(cleared)).is_greater(0)
	scatter.size = Vector2(20.0, 20.0)  # a setting change queues a regeneration
	await get_tree().process_frame
	runtime.set("Grid", _grid())
	await get_tree().process_frame
	await get_tree().process_frame
	for point in _points(scatter):
		assert_bool(cleared.has_point(point)).override_failure_message("instance back at %s" % point).is_false()


func test_an_emptied_runtime_grid_does_not_regenerate_every_frame() -> void:
	# #440 review: the per-frame check and the regeneration must agree on whether a grid is there.
	var runtime: Node = load(RUNTIME).new()
	runtime.set("Grid", _grid())
	_world.add_child(runtime)
	var layer := _layer(1.0)
	layer.navigation_filter = AreaScatterLayer.NavigationFilter.WALKABLE
	var scatter := _scatter(func(s: AreaScatter3D) -> void:
		s.navigation_runtime_path = NodePath("../" + runtime.name), layer)
	var generations := [0]
	scatter.generated.connect(func(_count: int, _capped: bool) -> void: generations[0] += 1)
	(runtime.get("Grid") as Resource).set("Data", PackedByteArray())
	scatter.regenerate()
	for i in 20:
		await get_tree().process_frame
	assert_int(generations[0]).is_less_equal(2)


func test_a_filtered_layer_without_a_grid_warns_once_at_run_time() -> void:
	var layer := _layer(1.0)
	layer.navigation_filter = AreaScatterLayer.NavigationFilter.WALKABLE
	var scatter := _scatter(Callable(), layer)
	var plain := _scatter()
	assert_bool(scatter._warned_no_navigation).is_false()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_bool(scatter._warned_no_navigation).is_true()
	assert_bool(scatter.is_processing()).is_true()
	assert_bool(plain._warned_no_navigation).is_false()
	assert_bool(plain.is_processing()).is_false()


func test_clear_area_removes_instances_in_a_world_rectangle() -> void:
	var scatter := _scatter(func(s: AreaScatter3D) -> void:
		s.position = Vector3(100, 0, 50)
		s.chunk_size = 5.0, _layer(2.0))
	var total := scatter.instance_count()
	var nodes_before := scatter.generated_nodes().size()
	# World rectangle x in [100, 105), z in [50, 55): local x, z in [0, 5), exactly one chunk.
	var removed := scatter.clear_area(Rect2(100, 50, 5, 5))
	assert_int(removed).is_between(25, 75)
	assert_int(scatter.instance_count()).is_equal(total - removed)
	assert_int(scatter.instance_transforms().size()).is_equal(total - removed)
	for point in _points(scatter):
		assert_bool(Rect2(0, 0, 5, 5).has_point(point)).is_false()
	await get_tree().process_frame
	assert_int(scatter.generated_nodes().size()).is_equal(nodes_before - 1)  # the emptied chunk is freed
	assert_int(scatter.clear_area(Rect2(100, 50, 5, 5))).is_equal(0)
	# A regeneration brings the instances back.
	assert_int(scatter.regenerate()).is_equal(total)


func test_instance_count_is_limited_and_reported() -> void:
	var scatter := _scatter(Callable(), _layer(1.0))
	var reports := []
	scatter.generated.connect(func(count: int, capped: bool) -> void: reports.append([count, capped]))
	assert_bool(scatter.is_capped()).is_false()
	scatter.max_instances = 100
	await get_tree().process_frame
	assert_int(scatter.instance_count()).is_equal(100)
	assert_int(scatter.instance_transforms().size()).is_equal(100)
	assert_bool(scatter.is_capped()).is_true()
	assert_array(reports).is_equal([[100, true]])
	assert_str("\n".join(scatter._get_configuration_warnings())).contains("100 instances placed")
	# The limit spans the layers, in order: a second layer gets nothing once the first used it all.
	scatter.layers = [_layer(1.0), _layer(1.0, 3)]
	assert_int(scatter.regenerate()).is_equal(100)
	for node in scatter.generated_nodes():
		assert_str(node.name).starts_with("Layer0_")


func test_output_is_one_multimesh_per_mesh_and_chunk() -> void:
	var layer := _layer(2.0)
	layer.meshes = [_mesh_a, null, _mesh_b]
	var scatter := _scatter(func(s: AreaScatter3D) -> void: s.chunk_size = 5.0, layer)
	var nodes := scatter.generated_nodes()
	assert_int(nodes.size()).is_equal(2 * 16)  # two meshes, 4 x 4 chunks of 5 m
	var transforms := scatter.instance_transforms()
	assert_int(transforms.size()).is_equal(scatter.instance_count())
	var seen := {}
	var at := 0
	for node: MultiMeshInstance3D in nodes:
		var multimesh := node.multimesh
		var key := [multimesh.mesh, node.name.get_slice("_", 2), node.name.get_slice("_", 3)]
		assert_bool(seen.has(key)).is_false()
		seen[key] = true
		assert_int(multimesh.instance_count).is_greater(0)
		var first := transforms[at].origin
		var chunk := Vector2i(floori((first.x + 10) / 5.0), floori((first.z + 10) / 5.0))
		assert_str(node.name).is_equal("Layer0_Mesh%d_Chunk%d_%d" % [
			0 if multimesh.mesh == _mesh_a else 1, chunk.x, chunk.y])
		for i in multimesh.instance_count:
			var origin := transforms[at + i].origin
			assert_object(Vector2i(floori((origin.x + 10) / 5.0), floori((origin.z + 10) / 5.0))).is_equal(chunk)
		at += multimesh.instance_count
	assert_int(at).is_equal(scatter.instance_count())
	# Generated nodes are internal and unsaved: they never show as regular children.
	assert_int(scatter.get_child_count()).is_equal(0)
	assert_object(nodes[0].owner).is_null()


func test_a_layer_change_regenerates() -> void:
	var layer := _layer(1.0)
	var scatter := _scatter(Callable(), layer)
	var original := scatter.instance_transforms()
	layer.random_seed = 99
	await get_tree().process_frame
	assert_array(scatter.instance_transforms()).is_not_equal(original)
	layer.density = 0.5
	await get_tree().process_frame
	assert_int(scatter.instance_count()).is_equal(200)


func test_bake_keeps_the_multimeshes_under_the_parent_and_can_be_undone() -> void:
	var parent := Node3D.new()
	_world.add_child(parent)
	var scatter := AreaScatter3D.new()
	scatter.layers = [_layer(1.0)]
	scatter.position = Vector3(3, 0, 0)
	parent.add_child(scatter)
	var nodes := scatter.generated_nodes()
	var expected := []
	for node: Node3D in nodes:
		expected.append(node.global_transform)
	var history := UndoRedo.new()
	var baked := scatter.bake(history)
	assert_array(baked).is_equal(nodes)
	assert_bool(scatter.is_inside_tree()).is_false()
	for i in baked.size():
		var node := baked[i] as Node3D
		assert_object(node.get_parent()).is_same(parent)
		assert_bool(node.has_meta(AreaScatter3D.GENERATED_META)).is_false()
		assert_object(node.global_transform).is_equal(expected[i])
	assert_bool(history.undo()).is_true()
	assert_object(scatter.get_parent()).is_same(parent)
	assert_array(scatter.generated_nodes()).is_equal(nodes)
	assert_int(parent.get_child_count()).is_equal(1)
	assert_object((nodes[0] as Node3D).global_transform).is_equal(expected[0])
	assert_bool(history.redo()).is_true()
	assert_object(nodes[0].get_parent()).is_same(parent)
	history.free()
	assert_bool(is_instance_valid(scatter)).is_false()


func test_generates_twenty_thousand_instances() -> void:
	var scatter := AreaScatter3D.new()
	scatter.size = Vector2(100, 100)
	var layer := _layer(2.0)
	layer.meshes = [_mesh_a, _mesh_b]
	layer.random_scale = Vector2(0.8, 1.2)
	scatter.layers = [layer]
	_world.add_child(scatter)
	var start := Time.get_ticks_usec()
	var count := scatter.regenerate()
	var msec := (Time.get_ticks_usec() - start) / 1000.0
	assert_int(count).is_equal(20000)
	assert_int(scatter.generated_nodes().size()).is_equal(2 * 16)  # 4 x 4 chunks of 32 m
	print("AreaScatter3D: %d instances in %.1f ms" % [count, msec])


func test_demo_scene_scatters_cover_and_clears_under_a_building() -> void:
	var demo: Node3D = load("res://demo/area_scatter/area_scatter_3d.tscn").instantiate()
	_world.add_child(demo)
	await get_tree().process_frame
	var scatter: AreaScatter3D = demo.get_node("Cover")
	# The grass mask is a NoiseTexture2D, generated on a thread; the node regenerates when it is ready.
	for i in 120:
		if scatter.instance_count() > 5000:
			break
		await get_tree().process_frame
	assert_int(scatter.instance_count()).is_greater(5000)
	assert_bool(scatter.is_capped()).is_false()
	# Rocks only on the blocked ridges, bushes only on walkable cells.
	var names := scatter.generated_nodes().map(func(node: Node) -> String: return node.name.get_slice("_", 0))
	for layer in ["Layer0", "Layer1", "Layer2"]:
		assert_bool(names.has(layer)).override_failure_message("%s placed nothing" % layer).is_true()
	var total := scatter.instance_count()
	var removed: int = demo.place_building(Vector2(10, 10))
	assert_int(removed).is_greater(0)
	assert_int(scatter.instance_count()).is_equal(total - removed)


func test_undoing_a_bake_with_a_navigation_layer_keeps_the_restored_chunks() -> void:
	# Re-entering the tree on undo sends a transform notification; a navigation-filtered node must not
	# regenerate (and free the restored chunks redo still refers to) when it did not move.
	var parent := Node3D.new()
	_world.add_child(parent)
	var scatter := AreaScatter3D.new()
	var layer := _layer(1.0)
	layer.navigation_filter = AreaScatterLayer.NavigationFilter.WALKABLE
	scatter.layers = [layer]
	scatter.navigation_grid = _grid()
	parent.add_child(scatter)
	await get_tree().process_frame
	var nodes := scatter.generated_nodes()
	assert_int(nodes.size()).is_greater(0)
	var history := UndoRedo.new()
	scatter.bake(history)
	assert_bool(history.undo()).is_true()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_array(scatter.generated_nodes()).is_equal(nodes)
	for node in nodes:
		assert_bool(is_instance_valid(node)).is_true()
	assert_bool(history.redo()).is_true()
	for node in nodes:
		assert_object(node.get_parent()).is_same(parent)
	history.free()
	# Moving the node still regenerates.
	var moved := _scatter(func(s: AreaScatter3D) -> void: s.navigation_grid = _grid(), layer)
	var before := moved.instance_transforms()
	moved.position = Vector3(5, 0, 0)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_array(moved.instance_transforms()).is_not_equal(before)
