extends GdUnitTestSuite
## M1-03: BaseEntity registers with its world's EntityRegistry on ready and unregisters on exit.

class SkipsSuperEntity extends BaseEntity:
	var ready_ran := false

	func _ready() -> void:
		ready_ran = true


var world: Node3D
var registry: EntityRegistry


func before_test() -> void:
	world = Node3D.new()
	registry = EntityRegistry.new()
	world.add_child(registry)
	add_child(world)


func after_test() -> void:
	if world.is_inside_tree():
		remove_child(world)
	world.free()


func test_a_unit_registers_exactly_once() -> void:
	var entity := BaseEntity.new()
	world.add_child(entity)
	assert_bool(entity.has_entity_id()).is_true()
	assert_object(registry.resolve(entity.entity_id)).is_same(entity)
	assert_int(registry.live_count()).is_equal(1)
	# A second tree entry (reparent) keeps one registration.
	var id := entity.entity_id
	entity.reparent(world)
	assert_int(registry.live_count()).is_equal(1)
	assert_bool(registry.contains(entity.entity_id)).is_true()
	assert_int(EntityId.index_of(entity.entity_id)).is_equal(EntityId.index_of(id))


func test_removal_unregisters_once_and_invalidates_the_accessor() -> void:
	var channel := EventChannel.new()
	var events: Array[GameEvent] = []
	channel.subscribe(func(event: GameEvent) -> void: events.append(event))
	registry.events = channel
	var entity: BaseEntity = auto_free(BaseEntity.new())
	world.add_child(entity)
	var id := entity.entity_id
	world.remove_child(entity)
	assert_int(entity.entity_id).is_equal(EntityId.INVALID)
	assert_bool(entity.has_entity_id()).is_false()
	assert_bool(registry.contains(id)).is_false()
	assert_int(registry.live_count()).is_equal(0)
	assert_array(events.map(func(e: GameEvent) -> StringName: return e.name)).contains_exactly([GameEvents.ENTITY_SPAWNED, GameEvents.ENTITY_DESPAWNED])
	assert_int(events[1].subject).is_equal(id)


func test_a_new_unit_after_despawn_gets_a_new_generation() -> void:
	var first := BaseEntity.new()
	world.add_child(first)
	var first_id := first.entity_id
	first.free()
	var second := BaseEntity.new()
	world.add_child(second)
	assert_int(EntityId.index_of(second.entity_id)).is_equal(EntityId.index_of(first_id))
	assert_int(EntityId.generation_of(second.entity_id)).is_equal(EntityId.generation_of(first_id) + 1)
	assert_object(registry.resolve(first_id)).is_null()
	second.free()


func test_subclasses_register_even_without_super() -> void:
	var skips: SkipsSuperEntity = SkipsSuperEntity.new()
	var building := BuildingEntity.new()
	var resource := ResourceEntity.new()
	var unit: UnitEntity = (load("res://demo/common/scenes/entities/units/soldier.tscn") as PackedScene).instantiate()
	for entity: BaseEntity in [skips, building, resource, unit]:
		world.add_child(entity)
		assert_bool(entity.has_entity_id()).override_failure_message("%s did not register" % entity.get_script().get_global_name()).is_true()
	assert_bool(skips.ready_ran).is_true()
	assert_bool(building.is_in_group("entities")).is_true()
	assert_bool(resource.is_in_group("entities")).is_true()
	assert_int(registry.live_count()).is_equal(4)
	for entity: BaseEntity in [skips, building, resource, unit]:
		entity.free()
	assert_int(registry.live_count()).is_equal(0)


func test_no_registry_leaves_the_entity_unregistered() -> void:
	remove_child(world)
	var lonely := Node3D.new()
	add_child(lonely)
	var entity := BaseEntity.new()
	lonely.add_child(entity)
	assert_bool(entity.has_entity_id()).is_false()
	remove_child(lonely)
	lonely.free()


func test_demo_scenes_register_their_units() -> void:
	remove_child(world)
	for scene_path: String in ["res://demo/sandbox/sandbox_3d.tscn", "res://demo/sandbox/sandbox_2d.tscn"]:
		var scene: Node = (load(scene_path) as PackedScene).instantiate()
		add_child(scene)
		var scene_registry := scene.find_children("*", "EntityRegistry", true, false)
		assert_int(scene_registry.size()).override_failure_message(scene_path).is_equal(1)
		assert_int((scene_registry[0] as EntityRegistry).live_count()).override_failure_message(scene_path).is_greater(0)
		remove_child(scene)
		scene.free()
