extends GdUnitTestSuite
## M2-01: NavigationProfile and the INavigationBackend conformance suite (C-07). Every case runs
## against the GDScript fake and the C# fake (on the RTSFramework.Navigation.NavigationBackend base).

const FAKE_GD := "res://tests/fixtures/navigation/fake_navigation_backend.gd"
const FAKE_CS := "res://tests/fixtures/navigation/FakeNavigationBackendCs.cs"
const SAVE_PATH := "user://test_navigation_profile.tres"


func _backends() -> Array[Node]:
	var list: Array[Node] = []
	for path: String in [FAKE_GD, FAKE_CS]:
		var backend: Node = auto_free((load(path) as Script).new())
		list.append(backend)
	return list


func _profile(dimension: int = SpatialDimension.DIM_3D) -> NavigationProfile:
	var profile := NavigationProfile.new()
	profile.dimension = dimension
	profile.agent_radius = 0.4
	profile.cell_size = 1.0
	profile.max_path_points = 8
	return profile


func test_backends_implement_the_contract() -> void:
	for backend in _backends():
		assert_array(NavigationBackendContract.missing_methods(backend)).is_empty()
	assert_array(NavigationBackendContract.missing_methods(auto_free(Node.new()))).has_size(NavigationBackendContract.METHODS.size())


func test_unprepared_backend_returns_empty_results_not_null() -> void:
	for backend in _backends():
		var name: String = (backend.get_script() as Script).resource_path.get_file()
		var empty: Variant = backend.find_path(Vector3.ZERO, Vector3(3, 0, 0))
		assert_int(typeof(empty)).override_failure_message(name).is_equal(TYPE_PACKED_VECTOR3_ARRAY)
		assert_array(empty).override_failure_message(name).is_empty()
		assert_array(backend.find_paths([[Vector3.ZERO, Vector3.ONE]])).override_failure_message(name).has_size(1)
		assert_vector(backend.next_path_position(Vector3(1, 0, 1), Vector3(3, 0, 0))).is_equal(Vector3(1, 0, 1))
		assert_bool(backend.is_reachable(Vector3.ZERO, Vector3.ONE)).is_false()
		assert_bool(backend.get_revision() != null).is_true()


func test_prepare_rejects_invalid_profiles() -> void:
	var bad := _profile()
	bad.agent_radius = 2.0
	for backend in _backends():
		assert_bool(backend.prepare(null, RID())).is_false()
		assert_bool(backend.prepare(bad, RID())).is_false()
		assert_bool(backend.prepare(_profile(), RID())).is_true()
		assert_int(backend.get_dimension()).is_equal(SpatialDimension.DIM_3D)


func test_paths_reachability_and_next_position_agree() -> void:
	for backend in _backends():
		backend.prepare(_profile(), RID())
		var path: PackedVector3Array = backend.find_path(Vector3.ZERO, Vector3(3, 0, 0))
		assert_array(path).contains_exactly([Vector3.ZERO, Vector3(1, 0, 0), Vector3(2, 0, 0), Vector3(3, 0, 0)])
		assert_bool(backend.is_reachable(Vector3.ZERO, Vector3(3, 0, 0))).is_true()
		assert_vector(backend.next_path_position(Vector3.ZERO, Vector3(3, 0, 0))).is_equal(Vector3(1, 0, 0))


func test_unreachable_target_gives_an_empty_path() -> void:
	for backend in _backends():
		backend.prepare(_profile(), RID())
		var before: Variant = backend.get_revision()
		backend.block(Rect2(4, -1, 2, 2))
		assert_bool(backend.get_revision() == before).is_false()
		assert_array(backend.find_path(Vector3.ZERO, Vector3(5, 0, 0))).is_empty()
		assert_bool(backend.is_reachable(Vector3.ZERO, Vector3(5, 0, 0))).is_false()
		assert_vector(backend.next_path_position(Vector3.ZERO, Vector3(5, 0, 0))).is_equal(Vector3.ZERO)


func test_batch_keeps_query_order_and_paths_are_capped() -> void:
	for backend in _backends():
		backend.prepare(_profile(), RID())
		var results: Array = backend.find_paths([[Vector3.ZERO, Vector3(2, 0, 0)], [Vector3.ZERO, Vector3(0, 0, 1)], "bad"])
		assert_int(results.size()).is_equal(3)
		assert_array(results[0]).contains_exactly([Vector3.ZERO, Vector3(1, 0, 0), Vector3(2, 0, 0)])
		assert_array(results[1]).contains_exactly([Vector3.ZERO, Vector3(0, 0, 1)])
		assert_array(results[2]).is_empty()
		var long: PackedVector3Array = backend.find_path(Vector3.ZERO, Vector3(20, 0, 0))
		assert_int(long.size()).is_equal(8)
		assert_vector(long[0]).is_equal(Vector3.ZERO)
		assert_vector(long[1]).is_equal(Vector3(1, 0, 0))


func test_2d_positions_stay_2d() -> void:
	for backend in _backends():
		backend.prepare(_profile(SpatialDimension.DIM_2D), RID())
		assert_int(backend.get_dimension()).is_equal(SpatialDimension.DIM_2D)
		var path_2d: Variant = backend.find_path(Vector2.ZERO, Vector2(0, 2))
		assert_int(typeof(path_2d)).is_equal(TYPE_PACKED_VECTOR2_ARRAY)
		assert_array(path_2d).contains_exactly([Vector2.ZERO, Vector2(0, 1), Vector2(0, 2)])
		assert_array(backend.find_path(Vector3.ZERO, Vector3.ONE)).is_empty()


func test_profile_round_trips_through_save_and_load() -> void:
	var profile := _profile(SpatialDimension.DIM_2D)
	profile.cost_multipliers = {&"mud": 2.5, &"road": 0.5}
	profile.diagonal_policy = NavigationProfile.DiagonalPolicy.ALWAYS
	profile.chunk_size = 16
	profile.domain = &"water"
	profile.query_budget = 10
	profile.cache_ttl_seconds = 0.0
	assert_int(ResourceSaver.save(profile, SAVE_PATH)).is_equal(OK)
	var loaded: NavigationProfile = ResourceLoader.load(SAVE_PATH, "", ResourceLoader.CACHE_MODE_IGNORE)
	for property: String in ["domain", "dimension", "agent_radius", "agent_height", "max_slope_degrees", "cell_size", "chunk_size",
			"cost_multipliers", "diagonal_policy", "max_path_points", "query_budget", "cache_ttl_seconds"]:
		assert_that(loaded.get(property)).override_failure_message(property).is_equal(profile.get(property))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))


func test_invalid_profiles_warn_instead_of_crashing() -> void:
	assert_array(_profile().get_warnings()).is_empty()
	var profile := NavigationProfile.new()
	profile.cell_size = 0.0
	profile.agent_radius = -1.0
	profile.chunk_size = 0
	profile.cost_multipliers = {&"lava": 0, &"ice": "fast"}
	profile.max_path_points = 1
	profile.query_budget = 0
	profile.cache_ttl_seconds = -1.0
	profile.agent_height = 0.0
	var warnings := profile.get_warnings()
	assert_int(warnings.size()).is_equal(9)
	assert_bool(profile.is_valid()).is_false()
	var wide := _profile()
	wide.agent_radius = 1.5
	assert_array(wide.get_warnings()).contains(["agent_radius (1.5) is larger than cell_size (1.0): the agent cannot fit in a cell"])


func test_clamp_moves_keeps_steps_off_blocked_ground() -> void:
	for backend in _backends():
		var name: String = (backend.get_script() as Script).resource_path.get_file()
		# Unprepared or malformed: empty, never null.
		assert_array(backend.clamp_moves(PackedVector3Array([Vector3.ZERO]), PackedVector3Array([Vector3.ONE]))).is_empty()
		backend.prepare(_profile(), RID())
		assert_array(backend.clamp_moves(PackedVector3Array([Vector3.ZERO]), PackedVector3Array())).is_empty()
		backend.block(Rect2(2, -5, 1, 10))
		var froms := PackedVector3Array([Vector3(1, 0, 0), Vector3(1.8, 0.5, 0), Vector3(1.8, 0, 0), Vector3(2.5, 0, 0)])
		var tos := PackedVector3Array([Vector3(1.5, 0, 0.5), Vector3(2.2, 0.5, 0.3), Vector3(3.5, 0, 0), Vector3(2.9, 0, 0)])
		var clamped: PackedVector3Array = backend.clamp_moves(froms, tos)
		assert_int(clamped.size()).override_failure_message(name).is_equal(4)
		# A free step is unchanged; a step into the wall slides along it and keeps the target height;
		# a step through the wall is refused; a start already inside a blocked area may leave it.
		assert_vector(clamped[0]).is_equal(tos[0])
		assert_vector(clamped[1]).override_failure_message(name).is_equal(Vector3(1.8, 0.5, 0.3))
		assert_vector(clamped[2]).override_failure_message(name).is_equal(froms[2])
		assert_vector(clamped[3]).is_equal(tos[3])
		backend.prepare(_profile(SpatialDimension.DIM_2D), RID())
		var flat: Variant = backend.clamp_moves(PackedVector2Array([Vector2(1.8, 0)]), PackedVector2Array([Vector2(2.2, 0.3)]))
		assert_int(typeof(flat)).is_equal(TYPE_PACKED_VECTOR2_ARRAY)
		assert_vector(flat[0]).override_failure_message(name).is_equal(Vector2(1.8, 0.3))
