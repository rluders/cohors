extends GdUnitTestSuite
## M1-02: EntityRegistry (C-02) assigns, reuses, and resolves EntityIds (C-01).

var registry: EntityRegistry


func before_test() -> void:
	registry = auto_free(EntityRegistry.new())


func _entity() -> Object:
	return auto_free(Node.new())


func test_register_and_resolve_round_trip() -> void:
	var a := _entity()
	var b := _entity()
	var id_a := registry.register(a)
	var id_b := registry.register(b)
	assert_bool(EntityId.is_valid(id_a)).is_true()
	assert_int(id_a).is_not_equal(id_b)
	assert_object(registry.resolve(id_a)).is_same(a)
	assert_object(registry.resolve(id_b)).is_same(b)
	assert_int(registry.id_of(a)).is_equal(id_a)
	assert_int(registry.live_count()).is_equal(2)
	# Registering again keeps the ID.
	assert_int(registry.register(a)).is_equal(id_a)
	assert_int(registry.live_count()).is_equal(2)


func test_unregister_removes_resolution_and_count() -> void:
	var a := _entity()
	var id := registry.register(a)
	assert_bool(registry.unregister(id)).is_true()
	assert_object(registry.resolve(id)).is_null()
	assert_bool(registry.contains(id)).is_false()
	assert_int(registry.id_of(a)).is_equal(EntityId.INVALID)
	assert_int(registry.live_count()).is_equal(0)
	assert_bool(registry.unregister(id)).is_false()


func test_index_reuse_bumps_the_generation_and_stale_ids_fail() -> void:
	var first := registry.register(_entity())
	registry.unregister(first)
	var replacement := _entity()
	var second := registry.register(replacement)
	assert_int(EntityId.index_of(second)).is_equal(EntityId.index_of(first))
	assert_int(EntityId.generation_of(second)).is_equal(EntityId.generation_of(first) + 1)
	# The stale ID never finds the new occupant.
	assert_object(registry.resolve(first)).is_null()
	assert_bool(registry.contains(first)).is_false()
	assert_bool(registry.unregister(first)).is_false()
	assert_object(registry.resolve(second)).is_same(replacement)


func test_invalid_and_unknown_ids_fail_safely() -> void:
	assert_object(registry.resolve(EntityId.INVALID)).is_null()
	assert_object(registry.resolve(EntityId.pack(0, 0))).is_null()
	assert_object(registry.resolve(EntityId.pack(99, 1))).is_null()
	assert_bool(registry.unregister(EntityId.pack(99, 1))).is_false()
	assert_int(registry.register(null)).is_equal(EntityId.INVALID)


func test_freed_entity_resolves_to_null() -> void:
	var node := Node.new()
	var id := registry.register(node)
	node.free()
	assert_object(registry.resolve(id)).is_null()
	assert_bool(registry.unregister(id)).is_true()


func test_live_ids_are_in_index_order() -> void:
	var ids: Array[int] = []
	for i in 5:
		ids.append(registry.register(_entity()))
	registry.unregister(ids[1])
	registry.unregister(ids[3])
	assert_array(registry.live_ids()).contains_exactly([ids[0], ids[2], ids[4]])
	var reused := registry.register(_entity())
	assert_int(EntityId.index_of(reused)).is_equal(3)
	assert_array(registry.live_ids()).contains_exactly([ids[0], ids[2], reused, ids[4]])


func test_max_generation_slot_is_retired_not_wrapped() -> void:
	var id := registry.register(_entity())
	registry._generations[EntityId.index_of(id)] = EntityId.MAX_GENERATION
	var max_id := EntityId.pack(EntityId.index_of(id), EntityId.MAX_GENERATION)
	assert_bool(registry.unregister(max_id)).is_true()
	var next := registry.register(_entity())
	assert_int(EntityId.index_of(next)).is_not_equal(EntityId.index_of(id))


func test_two_registries_in_a_scene_warn() -> void:
	var world: Node = auto_free(Node.new())
	var one := EntityRegistry.new()
	world.add_child(one)
	assert_array(one._get_configuration_warnings()).is_empty()
	var two := EntityRegistry.new()
	world.add_child(two)
	assert_array(one._get_configuration_warnings()).has_size(1)
	assert_array(two._get_configuration_warnings()).has_size(1)


func test_find_for_locates_the_world_registry() -> void:
	var world: Node = auto_free(Node.new())
	var world_registry := EntityRegistry.new()
	world.add_child(world_registry)
	var unit := Node.new()
	world.add_child(unit)
	add_child(world)
	assert_object(EntityRegistry.find_for(unit)).is_same(world_registry)
	remove_child(world)
