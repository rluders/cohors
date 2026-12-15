extends GdUnitTestSuite
## M0.5-01: the reference workload is parameterized, reproducible from its manifest, navigable, free of
## editor-only nodes, and boots headless at 100 units in 2D and 3D.

const SCENARIOS := {
	"2d": "res://benchmarks/scenarios/reference_2d.gd",
	"3d": "res://benchmarks/scenarios/reference_3d.gd",
}
## Node classes a reference scene may contain. Anything else (UI, debug draw, editor helpers) would
## change what is measured.
const ALLOWED_CLASSES: Array[String] = [
	"Node", "Node2D", "Node3D", "Camera2D", "Camera3D", "DirectionalLight3D",
	"NavigationRegion2D", "NavigationRegion3D", "NavigationAgent2D", "NavigationAgent3D",
	"StaticBody2D", "StaticBody3D", "CharacterBody2D", "CharacterBody3D",
	"CollisionShape2D", "CollisionShape3D", "MeshInstance3D", "Polygon2D", "Sprite3D",
]


func _manifest(count: int, seed: int) -> Dictionary:
	return ReferenceWorkload.build_manifest("reference_3d", "3d", "legacy_3d", "scene", "unit", count, seed, 0)


func test_scenarios_implement_the_contract() -> void:
	for dimension: String in SCENARIOS:
		var scenario: Object = load(SCENARIOS[dimension]).new()
		assert_array(BenchmarkScenarioContract.missing_methods(scenario)).is_empty()
		assert_str(scenario.get_dimension()).is_equal(dimension)


func test_unit_count_and_run_index_are_inputs() -> void:
	var scenario: ReferenceScenario = load(SCENARIOS["3d"]).new()
	assert_str(scenario.configure({"unit_count": 500, "run_index": 2})).is_empty()
	assert_int(scenario.get_unit_count()).is_equal(500)
	assert_int(scenario.run_index).is_equal(2)
	assert_str(scenario.configure({"unit_count": 0})).is_not_empty()
	assert_str(scenario.configure({"unit_count": ReferenceWorkload.MAX_UNITS + 1})).is_not_empty()


func test_same_manifest_reproduces_the_spawn_pattern() -> void:
	var manifest := _manifest(1000, 7)
	var points := ReferenceWorkload.spawn_points(manifest)
	assert_int(points.size()).is_equal(1000)
	assert_array(ReferenceWorkload.spawn_points(manifest)).is_equal(points)
	# The manifest survives a JSON round trip and still reproduces the pattern.
	var parsed: Dictionary = JSON.parse_string(JSON.stringify(manifest))
	var reparsed := ReferenceWorkload.spawn_points(parsed)
	for index in points.size():
		assert_vector(reparsed[index]).is_equal_approx(points[index], Vector2(0.0001, 0.0001))
	assert_array(ReferenceWorkload.spawn_points(_manifest(1000, 8))).is_not_equal(points)


func test_spawn_points_stay_in_the_spawn_area_and_off_obstacles() -> void:
	var area := Rect2(ReferenceWorkload.SPAWN_AREA[0], ReferenceWorkload.SPAWN_AREA[1],
		ReferenceWorkload.SPAWN_AREA[2], ReferenceWorkload.SPAWN_AREA[3])
	for count: int in ReferenceWorkload.SCALES:
		var manifest := _manifest(count, 1)
		var obstacles := ReferenceWorkload.obstacle_rects(manifest)
		for point in ReferenceWorkload.spawn_points(manifest):
			assert_bool(area.has_point(point)).is_true()
			for obstacle in obstacles:
				assert_bool(obstacle.has_point(point)).is_false()


func test_manifest_records_the_workload() -> void:
	for dimension: String in SCENARIOS:
		var scenario: ReferenceScenario = load(SCENARIOS[dimension]).new()
		var root: Node = auto_free(Node.new())
		add_child(root)
		assert_str(scenario.setup(root, 42)).is_empty()
		var manifest := scenario.get_manifest()
		for key: String in ["scene", "unit_scene", "unit_count", "dimension", "seed", "godot", "workload"]:
			assert_bool(manifest.has(key)).override_failure_message("manifest lacks %s" % key).is_true()
		assert_str(manifest["workload"]).is_equal("synthetic_2d" if dimension == "2d" else "legacy_3d")
		assert_int(manifest["seed"]).is_equal(42)
		scenario.teardown()


func test_2d_map_routes_around_the_centre_obstacles() -> void:
	var scenario: ReferenceScenario = load(SCENARIOS["2d"]).new()
	var root: Node = auto_free(Node.new())
	add_child(root)
	scenario.setup(root, 0)
	var map := root.get_child(0) as Node2D
	for i in 120:
		if map.is_navigation_ready():
			break
		await get_tree().physics_frame
	assert_bool(map.is_navigation_ready()).is_true()
	var scale := ReferenceWorkload.PIXELS_PER_METER
	var from := Vector2(-30.0, 0.0) * scale
	var to := Vector2(30.0, 0.0) * scale
	var rid := map.get_world_2d().navigation_map
	var path := NavigationServer2D.map_get_path(rid, from, to, true)
	assert_int(path.size()).is_greater(2)
	assert_vector(path[path.size() - 1]).is_equal_approx(to, Vector2(1.0, 1.0))
	var blocked := Rect2(-4.0 * scale, -8.0 * scale, 8.0 * scale, 16.0 * scale)
	for point in path:
		assert_bool(blocked.grow(-1.0).has_point(point)).is_false()
	scenario.teardown()


func test_scenes_boot_headless_at_100_units_with_only_allowed_nodes() -> void:
	for dimension: String in SCENARIOS:
		var scenario: ReferenceScenario = load(SCENARIOS[dimension]).new()
		scenario.configure({"unit_count": 100})
		var root: Node = auto_free(Node.new())
		add_child(root)
		assert_str(scenario.setup(root, 0)).is_empty()
		for i in 120:
			assert_str(scenario.tick()).is_empty()
			await get_tree().physics_frame
			if not scenario.get_spawned_units().is_empty():
				break
		var start := scenario.get_spawned_units().map(func(unit: Node) -> Variant: return unit.global_position)
		# A few more frames with every unit walking.
		for i in 30:
			assert_str(scenario.tick()).is_empty()
			await get_tree().physics_frame
		var moved := 0
		for index in start.size():
			if not scenario.get_spawned_units()[index].global_position.is_equal_approx(start[index]):
				moved += 1
		assert_int(moved).override_failure_message("%s: only %d of 100 units moved" % [dimension, moved]).is_greater(50)
		assert_int(scenario.get_spawned_units().size()).override_failure_message(
			"%s spawned %d units" % [dimension, scenario.get_spawned_units().size()]).is_equal(100)
		for node in root.find_children("*", "", true, false):
			assert_bool(node.get_class() in ALLOWED_CLASSES).override_failure_message(
				"%s scene has %s (%s)" % [dimension, node.get_path(), node.get_class()]).is_true()
		scenario.teardown()
		root.free()
		await get_tree().process_frame
