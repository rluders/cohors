extends GdUnitTestSuite
## A resource's collectable reports the entity's registry ID as its node ID (#396 review): a collectable
## saved in the scene is ready before its entity registers, so it must rebind once the entity has an ID.

var world: Node
var registry: EntityRegistry


func before_test() -> void:
	world = Node.new()
	registry = EntityRegistry.new()
	world.add_child(registry)
	add_child(world)


func after_test() -> void:
	if world.is_inside_tree():
		remove_child(world)
	world.free()


## A resource as a saved scene builds it: the collectable is already a child when the entity enters the tree.
func _resource_with_collectable(resource: Node) -> CollectableComponent:
	var container := Node.new()
	container.name = "Components"
	resource.add_child(container)
	var collectable := CollectableComponent.new()
	collectable.name = "Collectable"
	collectable.resource_amount = 50
	container.add_child(collectable)
	return collectable


func test_a_saved_2d_resource_collectable_carries_the_entity_id() -> void:
	var resource := ResourceEntity2D.new()
	var collectable := _resource_with_collectable(resource)
	world.add_child(resource)
	assert_bool(resource.has_entity_id()).is_true()
	assert_int(collectable.get_node_id()).is_equal(resource.entity_id)
	assert_int(resource.collect_resources(10)).is_equal(10)
	assert_int(resource.get_remaining_resources()).is_equal(40)


func test_a_saved_3d_resource_collectable_carries_the_entity_id() -> void:
	var resource := ResourceEntity.new()
	var collectable := _resource_with_collectable(resource)
	world.add_child(resource)
	assert_bool(resource.has_entity_id()).is_true()
	assert_int(collectable.get_node_id()).is_equal(resource.entity_id)
	assert_int(resource.collect_resources(10)).is_equal(10)


func test_a_created_2d_collectable_carries_the_entity_id() -> void:
	var resource := ResourceEntity2D.new()
	world.add_child(resource)
	assert_int(resource.get_collectable().get_node_id()).is_equal(resource.entity_id)


func test_the_collected_event_subject_is_the_entity_id() -> void:
	var resource := ResourceEntity2D.new()
	var collectable := _resource_with_collectable(resource)
	var channel := EventChannel.new()
	channel.domain = &"economy"
	collectable.channel = channel
	var subjects: Array[int] = []
	channel.subscribe(func(event: GameEvent) -> void: subjects.append(event.subject))
	world.add_child(resource)
	resource.collect_resources(5)
	assert_array(subjects).contains_exactly([resource.entity_id])


func test_re_entry_after_a_reparent_rebinds_with_the_amount_kept() -> void:
	var resource := ResourceEntity2D.new()
	var collectable := _resource_with_collectable(resource)
	world.add_child(resource)
	resource.collect_resources(20)
	var other := Node.new()
	world.add_child(other)
	resource.reparent(other)
	assert_int(collectable.get_node_id()).is_equal(resource.entity_id)
	assert_int(resource.get_remaining_resources()).is_equal(30)
