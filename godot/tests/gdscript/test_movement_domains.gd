extends GdUnitTestSuite
## M11-01: movement domains, domain-aware queries, and explicit connectors. Backends are the GDScript
## fake (straight lines, blocked rectangles): ground is blocked over a lake, water is blocked over land,
## air is open. Connectors: a shore between ground and water, a landing pad between ground and air.

const FAKE_GD := "res://tests/fixtures/navigation/fake_navigation_backend.gd"
const WATER := &"water"
const AIR := &"air"
const LAKE := Rect2(10, -5, 10, 10)


func _backend(domain: StringName, blocked: Array[Rect2]) -> Node:
	var profile := NavigationProfile.new()
	profile.domain = domain
	profile.agent_radius = 0.4
	profile.max_path_points = 64
	var backend: Node = auto_free((load(FAKE_GD) as Script).new())
	assert_bool(backend.prepare(profile, RID())).is_true()
	for area in blocked:
		backend.block(area)
	return backend


func _profile(domain: StringName) -> NavigationProfile:
	var profile := NavigationProfile.new()
	profile.domain = domain
	profile.agent_radius = 0.4
	return profile


func _world() -> DomainNavigation:
	var registry := MovementDomainRegistry.new()
	assert_bool(registry.register(MovementDomain.make(WATER, SpatialDimension.DIM_3D))).is_true()
	assert_bool(registry.register(MovementDomain.make(AIR, SpatialDimension.DIM_3D))).is_true()
	var nav := DomainNavigation.new(registry)
	assert_int(nav.bind_backend(MovementDomain.GROUND, _backend(MovementDomain.GROUND, [LAKE]))).is_equal(DomainNavigation.Reason.OK)
	assert_int(nav.bind_backend(WATER, _backend(WATER, [Rect2(-100, -100, 110, 200), Rect2(20, -100, 100, 200)]))).is_equal(DomainNavigation.Reason.OK)
	assert_int(nav.bind_backend(AIR, _backend(AIR, []))).is_equal(DomainNavigation.Reason.OK)
	assert_int(nav.add_connector(DomainConnector.make(&"shore_west", &"shore", MovementDomain.GROUND, Vector3(9, 0, 0), WATER, Vector3(11, 0, 0)))).is_equal(DomainNavigation.Reason.OK)
	assert_int(nav.add_connector(DomainConnector.make(&"pad", &"landing", MovementDomain.GROUND, Vector3(0, 0, 5), AIR, Vector3(0, 8, 5), 2.0))).is_equal(DomainNavigation.Reason.OK)
	return nav


func test_profile_defaults_to_ground_and_rejects_an_empty_domain() -> void:
	var profile := NavigationProfile.new()
	assert_str(profile.domain).is_equal(MovementDomain.GROUND)
	assert_bool(profile.is_valid()).is_true()
	profile.domain = &""
	assert_bool(profile.is_valid()).is_false()


func test_registry_starts_with_ground_and_rejects_duplicates_and_invalid_domains() -> void:
	var registry := MovementDomainRegistry.new()
	assert_array(registry.ids()).contains_exactly([MovementDomain.GROUND])
	assert_bool(registry.register(MovementDomain.make(MovementDomain.GROUND))).is_false()
	assert_bool(registry.register(MovementDomain.make(&""))).is_false()
	assert_bool(registry.register(MovementDomain.make(&"zeta"))).is_true()
	assert_bool(registry.register(MovementDomain.make(&"alpha"))).is_true()
	assert_array(registry.ids()).contains_exactly([&"alpha", MovementDomain.GROUND, &"zeta"])


func test_ground_only_setup_answers_exactly_what_the_backend_answers() -> void:
	var ground := _backend(MovementDomain.GROUND, [LAKE])
	var nav := DomainNavigation.new()
	assert_int(nav.bind_backend(MovementDomain.GROUND, ground)).is_equal(DomainNavigation.Reason.OK)
	var profile := _profile(MovementDomain.GROUND)
	var queries := [[Vector3.ZERO, Vector3(5, 0, 0)], [Vector3.ZERO, Vector3(30, 0, 0)], [Vector3(0, 0, 3), Vector3(8, 0, 3)]]
	assert_array(nav.find_paths(profile, queries)).is_equal(ground.find_paths(queries))
	for query in queries:
		assert_array(nav.find_path(profile, query[0], query[1])).is_equal(ground.find_path(query[0], query[1]))
	assert_array(nav.find_route(MovementDomain.GROUND, Vector3.ZERO, MovementDomain.GROUND, Vector3(5, 0, 0))[0].path).is_equal(ground.find_path(Vector3.ZERO, Vector3(5, 0, 0)))


func test_ground_unit_cannot_route_through_water() -> void:
	var nav := _world()
	var ground := _profile(MovementDomain.GROUND)
	assert_array(nav.find_path(ground, Vector3.ZERO, Vector3(30, 0, 0))).is_empty()
	assert_bool(nav.is_reachable(ground, Vector3.ZERO, Vector3(30, 0, 0))).is_false()
	assert_array(nav.find_route(MovementDomain.GROUND, Vector3.ZERO, MovementDomain.GROUND, Vector3(30, 0, 0))).is_empty()
	# Water-only space is not on the ground map: the goal is unreachable for a ground profile.
	assert_array(nav.find_path(ground, Vector3.ZERO, Vector3(15, 0, 0))).is_empty()
	# A water unit swims there, and cannot leave the water.
	var water := _profile(WATER)
	assert_array(nav.find_path(water, Vector3(12, 0, 0), Vector3(18, 0, 0))).is_not_empty()
	assert_array(nav.find_path(water, Vector3(12, 0, 0), Vector3(5, 0, 0))).is_empty()


func test_unregistered_or_unbound_domains_answer_empty_and_say_why() -> void:
	var nav := _world()
	assert_int(nav.validate_domain(&"lava")).is_equal(DomainNavigation.Reason.UNKNOWN_DOMAIN)
	nav.registry.register(MovementDomain.make(&"lava"))
	assert_int(nav.validate_domain(&"lava")).is_equal(DomainNavigation.Reason.UNBOUND)
	assert_int(nav.validate_domain(WATER)).is_equal(DomainNavigation.Reason.OK)
	assert_int(nav.validate_query(_profile(&"lava"), Vector3.ZERO)).is_equal(DomainNavigation.Reason.UNBOUND)
	assert_array(nav.find_path(_profile(&"lava"), Vector3.ZERO, Vector3.ONE)).is_empty()
	# find_paths never returns null: one empty packed array per query, typed from its `from`.
	var results := nav.find_paths(_profile(&"lava"), [[Vector3.ZERO, Vector3.ONE], [Vector2.ZERO, Vector2.ONE]])
	assert_int(results.size()).is_equal(2)
	assert_bool(results[0] is PackedVector3Array and results[0].is_empty()).is_true()
	assert_bool(results[1] is PackedVector2Array and results[1].is_empty()).is_true()
	assert_array(nav.find_route(&"lava", Vector3.ZERO, MovementDomain.GROUND, Vector3.ONE)).is_empty()


func test_a_profile_of_the_wrong_dimension_is_refused_with_a_reason() -> void:
	var nav := _world()
	var flat := _profile(MovementDomain.GROUND)
	flat.dimension = SpatialDimension.DIM_2D
	assert_int(nav.validate_query(flat, Vector3.ZERO)).is_equal(DomainNavigation.Reason.DIMENSION_MISMATCH)
	assert_int(nav.validate_query(_profile(MovementDomain.GROUND), Vector2.ZERO)).is_equal(DomainNavigation.Reason.DIMENSION_MISMATCH)
	assert_int(nav.validate_query(_profile(MovementDomain.GROUND), Vector3.ZERO)).is_equal(DomainNavigation.Reason.OK)
	var results := nav.find_paths(flat, [[Vector3.ZERO, Vector3(5, 0, 0)]])
	assert_bool(results[0] is PackedVector3Array and results[0].is_empty()).is_true()
	assert_str(DomainNavigation.describe(DomainNavigation.Reason.DIMENSION_MISMATCH)).is_not_empty()


func test_binding_rejects_bad_backends_and_connectors_with_a_reason() -> void:
	var nav := _world()
	assert_int(nav.bind_backend(&"nope", _backend(&"nope", []))).is_equal(DomainNavigation.Reason.UNKNOWN_DOMAIN)
	assert_int(nav.bind_backend(WATER, auto_free(Node.new()))).is_equal(DomainNavigation.Reason.INVALID_BACKEND)
	nav.registry.register(MovementDomain.make(&"deck", SpatialDimension.DIM_2D))
	assert_int(nav.bind_backend(&"deck", _backend(&"deck", []))).is_equal(DomainNavigation.Reason.DIMENSION_MISMATCH)
	assert_int(nav.add_connector(DomainConnector.make(&"pad", &"landing", MovementDomain.GROUND, Vector3.ZERO, AIR, Vector3.ONE))).is_equal(DomainNavigation.Reason.DUPLICATE_CONNECTOR)
	assert_int(nav.add_connector(DomainConnector.make(&"x", &"portal", MovementDomain.GROUND, Vector3.ZERO, &"lava", Vector3.ONE))).is_equal(DomainNavigation.Reason.UNBOUND)
	assert_int(nav.add_connector(DomainConnector.make(&"y", &"portal", MovementDomain.GROUND, Vector3.ZERO, WATER, Vector2.ONE))).is_equal(DomainNavigation.Reason.INVALID_CONNECTOR)
	assert_int(nav.add_connector(DomainConnector.make(&"z", &"portal", WATER, Vector3.ZERO, WATER, Vector3.ONE))).is_equal(DomainNavigation.Reason.INVALID_CONNECTOR)
	assert_int(nav.add_connector(null)).is_equal(DomainNavigation.Reason.INVALID_CONNECTOR)


func test_a_connector_is_the_only_way_across_domains() -> void:
	var nav := _world()
	var route := nav.find_route(MovementDomain.GROUND, Vector3(3, 0, 0), WATER, Vector3(15, 0, 0))
	assert_int(route.size()).is_equal(2)
	assert_str(route[0].domain).is_equal(MovementDomain.GROUND)
	assert_str(route[0].connector).is_equal(&"shore_west")
	assert_vector(route[0].path[route[0].path.size() - 1]).is_equal(Vector3(9, 0, 0))
	assert_str(route[1].domain).is_equal(WATER)
	assert_vector(route[1].path[0]).is_equal(Vector3(11, 0, 0))
	assert_vector(route[1].path[route[1].path.size() - 1]).is_equal(Vector3(15, 0, 0))
	# Bidirectional by default: back out of the water the same way.
	assert_int(nav.find_route(WATER, Vector3(15, 0, 0), MovementDomain.GROUND, Vector3(3, 0, 0)).size()).is_equal(2)
	# Air is joined to ground only: water to air has no connector chain of its own, but goes via ground.
	var via_ground := nav.find_route(WATER, Vector3(15, 0, 0), AIR, Vector3(0, 8, 9))
	assert_array(via_ground.map(func(leg: Dictionary) -> StringName: return leg.domain)).contains_exactly([WATER, MovementDomain.GROUND, AIR])
	# Remove the shore and the water becomes unreachable from the ground.
	assert_bool(nav.remove_connector(&"shore_west")).is_true()
	assert_array(nav.find_route(MovementDomain.GROUND, Vector3(3, 0, 0), WATER, Vector3(15, 0, 0))).is_empty()
	assert_array(nav.find_route(WATER, Vector3(15, 0, 0), AIR, Vector3(0, 8, 9))).is_empty()


func test_one_way_connectors_do_not_cross_backwards() -> void:
	var nav := _world()
	assert_int(nav.add_connector(DomainConnector.make(&"drop", &"portal", MovementDomain.GROUND, Vector3(1, 0, -4), AIR, Vector3(1, 8, -4), 0.0, false))).is_equal(DomainNavigation.Reason.OK)
	assert_bool(nav.remove_connector(&"pad")).is_true()
	assert_int(nav.find_route(MovementDomain.GROUND, Vector3.ZERO, AIR, Vector3(1, 8, 0)).size()).is_equal(2)
	assert_array(nav.find_route(AIR, Vector3(1, 8, 0), MovementDomain.GROUND, Vector3.ZERO)).is_empty()


func test_cheapest_route_wins_and_ties_break_on_connector_id_regardless_of_insertion_order() -> void:
	var first := _world()
	var second := _world()
	for nav in [first, second]:
		nav.remove_connector(&"pad")
	var twin_a := DomainConnector.make(&"a_pad", &"landing", MovementDomain.GROUND, Vector3(0, 0, 5), AIR, Vector3(0, 8, 5), 1.0)
	var twin_b := DomainConnector.make(&"b_pad", &"landing", MovementDomain.GROUND, Vector3(0, 0, -5), AIR, Vector3(0, 8, -5), 1.0)
	first.add_connector(twin_b)
	first.add_connector(twin_a)
	second.add_connector(twin_a.duplicate())
	second.add_connector(twin_b.duplicate())
	# From the origin both pads are 5 away and the goal is symmetric: a tie.
	var tie_1 := first.find_route(MovementDomain.GROUND, Vector3.ZERO, AIR, Vector3(0, 8, 0))
	var tie_2 := second.find_route(MovementDomain.GROUND, Vector3.ZERO, AIR, Vector3(0, 8, 0))
	assert_str(tie_1[0].connector).is_equal(&"a_pad")
	assert_array(tie_1).is_equal(tie_2)
	# Closer to the south pad: the cheaper route is chosen over the lower id.
	assert_str(first.find_route(MovementDomain.GROUND, Vector3(0, 0, -3), AIR, Vector3(0, 8, -3))[0].connector).is_equal(&"b_pad")


func test_batch_keeps_order_mixes_domains_and_malformed_queries() -> void:
	var nav := _world()
	var queries := [
		[MovementDomain.GROUND, Vector3.ZERO, MovementDomain.GROUND, Vector3(5, 0, 0)],
		[MovementDomain.GROUND, Vector3.ZERO, WATER, Vector3(15, 0, 0)],
		[MovementDomain.GROUND, Vector3.ZERO, MovementDomain.GROUND, Vector3(30, 0, 0)],
		"bad",
		[WATER, Vector3(12, 0, 0), WATER, Vector3(18, 0, 0)],
		[&"lava", Vector3.ZERO, &"lava", Vector3.ONE],
	]
	var results := nav.find_routes(queries)
	assert_int(results.size()).is_equal(6)
	assert_int(results[0].size()).is_equal(1)
	assert_int(results[1].size()).is_equal(2)
	assert_array(results[2]).is_empty()
	assert_array(results[3]).is_empty()
	assert_int(results[4].size()).is_equal(1)
	assert_array(results[5]).is_empty()
	assert_array(nav.find_routes(queries)).is_equal(results)
	for i in queries.size():
		if queries[i] is Array:
			assert_array(nav.find_routes([queries[i]])[0]).is_equal(results[i])


func test_route_cache_is_invalidated_by_revisions_of_each_domain_and_the_connector_set() -> void:
	var nav := _world()
	var start := Vector3(3, 0, 0)
	var goal := Vector3(15, 0, 0)
	var revision := nav.get_revision()
	var route := nav.find_route(MovementDomain.GROUND, start, WATER, goal)
	assert_dict(nav.get_route_cache_stats()).contains_key_value("misses", 1)
	assert_array(nav.find_route(MovementDomain.GROUND, start, WATER, goal)).is_equal(route)
	assert_dict(nav.get_route_cache_stats()).contains_key_value("hits", 1)
	# A change in the water domain changes the revision and the next answer is recomputed.
	nav.get_backend(WATER).block(Rect2(12, -1, 2, 2))
	assert_bool(nav.get_revision() == revision).is_false()
	assert_array(nav.find_route(MovementDomain.GROUND, start, WATER, goal)).is_empty()
	assert_dict(nav.get_route_cache_stats()).contains_key_value("misses", 2)
	# A change in the ground domain alone does too.
	var after_water := nav.get_revision()
	nav.get_backend(MovementDomain.GROUND).block(Rect2(40, 40, 1, 1))
	assert_bool(nav.get_revision() == after_water).is_false()
	# So does the connector set.
	var after_ground := nav.get_revision()
	nav.remove_connector(&"pad")
	assert_bool(nav.get_revision() == after_ground).is_false()


func test_flatten_joins_the_legs_in_order() -> void:
	var nav := _world()
	var route := nav.find_route(MovementDomain.GROUND, Vector3(3, 0, 0), WATER, Vector3(15, 0, 0))
	var joined: PackedVector3Array = DomainNavigation.flatten(route)
	assert_int(joined.size()).is_equal(route[0].path.size() + route[1].path.size())
	assert_vector(joined[0]).is_equal(Vector3(3, 0, 0))
	assert_vector(joined[joined.size() - 1]).is_equal(Vector3(15, 0, 0))
	assert_bool(DomainNavigation.flatten([]) is PackedVector3Array).is_true()
	assert_bool(DomainNavigation.flatten([], true) is PackedVector2Array).is_true()


func test_editing_a_connector_after_it_is_added_invalidates_cached_routes() -> void:
	var nav := _world()
	var start := Vector3(3, 0, 0)
	var goal := Vector3(0, 8, 9)
	var cached := nav.find_route(MovementDomain.GROUND, start, AIR, goal)
	assert_str(cached[0].connector).is_equal(&"pad")
	var pad: DomainConnector = nav._connectors[&"pad"]
	var revision := nav.get_revision()
	pad.cost = 1000.0
	assert_bool(nav.get_revision() == revision).is_false()
	nav.add_connector(DomainConnector.make(&"cheap", &"landing", MovementDomain.GROUND, Vector3(4, 0, 0), AIR, Vector3(4, 8, 0), 1.0))
	var after := nav.find_route(MovementDomain.GROUND, start, AIR, goal)
	assert_str(after[0].connector).is_equal(&"cheap")
	# Editing the connector now in use recomputes again: `cheap` is now dearer than `pad` (1000).
	var misses: int = nav.get_route_cache_stats().misses
	(nav._connectors[&"cheap"] as DomainConnector).cost = 5000.0
	assert_str(nav.find_route(MovementDomain.GROUND, start, AIR, goal)[0].connector).is_equal(&"pad")
	assert_int(nav.get_route_cache_stats().misses).is_equal(misses + 1)


func test_a_connector_id_cannot_change_after_it_is_added() -> void:
	var nav := _world()
	var pad: DomainConnector = nav._connectors[&"pad"]
	pad.id = &"renamed"
	assert_str(pad.id).is_equal(&"pad")
	assert_array(nav.connector_ids()).contains_exactly([&"pad", &"shore_west"])
	# A removed connector is no longer watched.
	assert_bool(nav.remove_connector(&"pad")).is_true()
	var revision := nav.get_revision()
	pad.cost = 3.0
	assert_bool(nav.get_revision() == revision).is_true()


func test_route_cache_empties_on_a_revision_change_and_is_capped() -> void:
	var nav := _world()
	nav.find_route(MovementDomain.GROUND, Vector3(3, 0, 0), WATER, Vector3(15, 0, 0))
	nav.find_route(MovementDomain.GROUND, Vector3(3, 0, 1), WATER, Vector3(15, 0, 0))
	assert_int(nav.get_route_cache_stats().entries).is_equal(2)
	nav.get_backend(MovementDomain.GROUND).block(Rect2(40, 40, 1, 1))
	nav.find_route(MovementDomain.GROUND, Vector3(3, 0, 2), WATER, Vector3(15, 0, 0))
	assert_int(nav.get_route_cache_stats().entries).is_equal(1)
	for i in DomainNavigation.MAX_CACHED_ROUTES + 20:
		nav.find_route(MovementDomain.GROUND, Vector3(3, 0, 0), WATER, Vector3(15, 0, 0.001 * (i + 1)))
	assert_int(nav.get_route_cache_stats().entries).is_equal(DomainNavigation.MAX_CACHED_ROUTES)


class CountingBackend extends "res://tests/fixtures/navigation/fake_navigation_backend.gd":
	var calls := 0
	var pairs := 0

	func find_path(from: Variant, to: Variant) -> Variant:
		calls += 1
		pairs += 1
		return super.find_path(from, to)

	func find_paths(queries: Array) -> Array:
		calls += 1
		pairs += queries.size()
		var results: Array = []
		for query: Array in queries:
			results.append(super.find_path(query[0], query[1]))
		return results


## Small search-cost check: a chain of domains where every pair is joined by several connectors. Legs
## are batched (one backend call per domain per step) and the total work stays bounded.
func test_route_search_on_a_connector_mesh_is_batched_and_bounded() -> void:
	var count := 5
	var registry := MovementDomainRegistry.new()
	var nav := DomainNavigation.new(registry)
	var backends: Array = []
	for d in count:
		var id := MovementDomain.GROUND if d == 0 else StringName("d%d" % d)
		if d > 0:
			registry.register(MovementDomain.make(id, SpatialDimension.DIM_3D))
		var profile := _profile(id)
		profile.max_path_points = 64
		var backend: Node = auto_free(CountingBackend.new())
		backend.prepare(profile, RID())
		backends.append(backend)
		nav.bind_backend(id, backend)
	var made := 0
	for a in count:
		for b in range(a + 1, count):
			for k in 3:
				var from_id := MovementDomain.GROUND if a == 0 else StringName("d%d" % a)
				var to_id := StringName("d%d" % b)
				nav.add_connector(DomainConnector.make(StringName("c%d_%d_%d" % [a, b, k]), &"portal", from_id, Vector3(k, 0, a), to_id, Vector3(k, 0, b), 1.0))
				made += 1
	var started := Time.get_ticks_usec()
	var route := nav.find_route(MovementDomain.GROUND, Vector3.ZERO, &"d4", Vector3(0, 0, 9))
	var elapsed_ms := (Time.get_ticks_usec() - started) / 1000.0
	assert_array(route).is_not_empty()
	var calls := 0
	for backend in backends:
		calls += backend.calls
	print("domain route search: %d domains, %d connectors, %d backend calls, %.1f ms" % [count, made, calls, elapsed_ms])
	# Deterministic: the same query answers the same route.
	assert_array(nav.find_route(MovementDomain.GROUND, Vector3.ZERO, &"d4", Vector3(0, 0, 9))).is_equal(route)
	# Pruning keeps the number of backend calls far below the number of connector sequences.
	assert_int(calls).is_less(200)
