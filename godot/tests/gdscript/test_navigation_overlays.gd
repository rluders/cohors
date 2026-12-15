extends GdUnitTestSuite
## M2-11: navigation debug overlays toggle without leaks, draw at the right scale, respect the draw
## budget, take the path from the backend, and stay off at runtime unless enabled.

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const GRID_BACKEND := "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"
const RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"

var _world: Node


func after_test() -> void:
	if is_instance_valid(_world):
		_world.free()


## width x height cells of `cell` units from `origin`; a wall column at x = width / 2 except the last row.
func _grid(width: int, height: int, cell: float, origin: Vector2) -> Resource:
	var cost := PackedInt32Array()
	cost.resize(width * height)
	cost.fill(100)
	cost[0] = 300
	var elevation := PackedFloat32Array()
	elevation.resize(width * height)
	var blocked := PackedByteArray()
	blocked.resize(width * height)
	for y in height - 1:
		blocked[y * width + width / 2] = 1
	var grid: Resource = load(GRID_RESOURCE).new()
	assert_str(grid.set_cells(width, height, cell, 4, origin, cost, elevation, blocked)).is_empty()
	return grid


func _setup(dimension: int, grid: Resource) -> Array:
	_world = Node.new()
	add_child(_world)
	var runtime: Node = load(RUNTIME).new()
	runtime.name = "Runtime"
	runtime.set("Grid", grid)
	_world.add_child(runtime)
	var backend: Node = load(GRID_BACKEND).new()
	backend.name = "Backend"
	backend.set("Runtime", runtime)
	backend.set("Implementation", 1)
	_world.add_child(backend)
	var profile := NavigationProfile.new()
	profile.dimension = dimension
	assert_bool(backend.prepare(profile, RID())).is_true()
	var overlay: Node = NavigationGridOverlay2D.new() if dimension == 2 else NavigationGridOverlay3D.new()
	_world.add_child(overlay)
	overlay.runtime_path = overlay.get_path_to(runtime)
	overlay.backend_path = overlay.get_path_to(backend)
	return [overlay, runtime, backend]


func _render(overlay: Node) -> void:
	if overlay is NavigationGridOverlay2D:
		overlay.queue_redraw()
		await get_tree().process_frame
		await get_tree().process_frame
	else:
		overlay.redraw()


func test_overlays_are_off_at_runtime_unless_enabled() -> void:
	for dimension in [2, 3]:
		var parts := _setup(dimension, _grid(8, 8, 1.0, Vector2.ZERO))
		var overlay: Node = parts[0]
		await _render(overlay)
		assert_bool(overlay.is_active()).is_false()
		assert_int(overlay.stats["drawn_cells"]).is_equal(0)
		assert_int(overlay.get_child_count(true)).is_equal(0)
		_world.free()


func test_toggling_does_not_leak_nodes() -> void:
	for dimension in [2, 3]:
		var parts := _setup(dimension, _grid(8, 8, 1.0, Vector2.ZERO))
		var overlay: Node = parts[0]
		await get_tree().process_frame
		await get_tree().process_frame
		var nodes_before := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
		for i in 5:
			overlay.enabled_at_runtime = true
			await _render(overlay)
			assert_int(overlay.stats["drawn_cells"]).is_equal(64)
			overlay.enabled_at_runtime = false
			await _render(overlay)
			assert_int(overlay.stats["drawn_cells"]).is_equal(0)
		assert_float(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)).is_equal(nodes_before)
		# The 3D overlay uses only internal children (never saved) and none while off.
		assert_int(overlay.get_child_count()).is_equal(0)
		_world.free()


func test_2d_and_3d_use_the_grid_scale_and_origin() -> void:
	for dimension in [2, 3]:
		var parts := _setup(dimension, _grid(10, 6, 2.5, Vector2(-5, 3)))
		var overlay: Node = parts[0]
		overlay.enabled_at_runtime = true
		overlay.track_mouse = false
		overlay.hover_point = Vector2(-5 + 2.5 * 3 + 1.0, 3 + 2.5 * 2 + 1.0)
		await _render(overlay)
		assert_vector(overlay.model.cell_rect(Vector2i(3, 2)).position).is_equal(Vector2(2.5, 8))
		assert_vector(overlay.model.cell_rect(Vector2i(3, 2)).size).is_equal(Vector2(2.5, 2.5))
		assert_vector(overlay.hover_info["cell"]).is_equal(Vector2i(3, 2))
		assert_bool(overlay.hover_info["blocked"]).is_false()
		assert_vector(overlay.hover_info["chunk"]).is_equal(Vector2i(0, 0))
		assert_int(overlay.hover_info["chunk_revision"]).is_equal(0)
		assert_str(overlay.hover_info["profile"]["implementation"]).is_equal("managed")
		if dimension == 3:
			var mesh: ImmediateMesh = overlay._mesh_instance.mesh
			var aabb := mesh.get_aabb()
			assert_float(aabb.position.x).is_equal_approx(-5.0, 0.001)
			assert_float(aabb.position.z).is_equal_approx(3.0, 0.001)
			assert_float(aabb.size.x).is_equal_approx(25.0, 0.001)
			assert_float(aabb.size.z).is_equal_approx(15.0, 0.001)
		_world.free()


func test_hover_shows_the_live_revision() -> void:
	var parts := _setup(2, _grid(8, 8, 1.0, Vector2.ZERO))
	var overlay: Node = parts[0]
	var runtime: Node = parts[1]
	overlay.enabled_at_runtime = true
	overlay.track_mouse = false
	overlay.hover_point = Vector2(1.5, 1.5)
	runtime.set_cells_blocked(Rect2i(1, 1, 1, 1), true)
	await _render(overlay)
	assert_bool(overlay.hover_info["blocked"]).is_true()
	assert_int(overlay.hover_info["chunk_revision"]).is_equal(1)
	assert_str(NavigationGridOverlayModel.format_info(overlay.hover_info)).contains("revision 1")


func test_large_grids_respect_the_draw_budget() -> void:
	for dimension in [2, 3]:
		var parts := _setup(dimension, _grid(200, 200, 1.0, Vector2.ZERO))
		var overlay: Node = parts[0]
		overlay.enabled_at_runtime = true
		overlay.track_mouse = false
		overlay.max_cells = 1000
		overlay.show_flow = true
		overlay.flow_goal = Vector2(10.5, 10.5)
		overlay.hover_point = Vector2(150.5, 150.5)
		await _render(overlay)
		assert_int(overlay.stats["drawn_cells"]).is_less_equal(1000)
		assert_bool(overlay.stats["truncated"]).is_true()
		assert_int(overlay.stats["flow_arrows"]).is_less_equal(1000)
		# The window follows the hovered cell.
		assert_bool(overlay.model.visible_rect(Vector2i(150, 150), 1000).has_point(Vector2i(150, 150))).is_true()
		_world.free()


func test_path_overlay_follows_the_backend() -> void:
	for dimension in [2, 3]:
		var parts := _setup(dimension, _grid(12, 8, 1.0, Vector2.ZERO))
		var overlay: Node = parts[0]
		var backend: Node = parts[2]
		overlay.enabled_at_runtime = true
		overlay.track_mouse = false
		overlay.show_path = true
		overlay.path_from = Vector2(1.5, 1.5)
		overlay.path_to = Vector2(10.5, 1.5)
		await _render(overlay)
		var expected: Variant = backend.find_path(Vector2(1.5, 1.5), Vector2(10.5, 1.5)) if dimension == 2 \
			else backend.find_path(Vector3(1.5, 0, 1.5), Vector3(10.5, 0, 1.5))
		assert_int(overlay.stats["path_points"]).is_equal(expected.size())
		assert_int(overlay.stats["path_points"]).is_greater(10)
		_world.free()
