extends GdUnitTestSuite
## M1-08: selection by EntityId with a fixed camera; E-02 events on the selection channel.


var viewport: SubViewport
var registry: EntityRegistry
var manager: SelectionManager
var channel: EventChannel
var events: Array[GameEvent] = []
var camera: Camera3D


func before_test() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(800, 600)
	viewport.own_world_3d = true
	add_child(viewport)
	camera = Camera3D.new()
	viewport.add_child(camera)
	camera.look_at_from_position(Vector3(0.0, 20.0, 20.0), Vector3.ZERO)
	registry = EntityRegistry.new()
	viewport.add_child(registry)
	channel = EventChannel.new()
	events.clear()
	channel.subscribe(func(event: GameEvent) -> void: events.append(event))
	manager = SelectionManager.new()
	manager.selection_events = channel
	manager.set_process(false)
	viewport.add_child(manager)


func after_test() -> void:
	remove_child(viewport)
	viewport.free()


## A static selectable entity: a StaticBody3D running BaseEntity with a SelectableComponent. The demo
## Soldier snaps to the navigation map, which this world does not have.
func _soldier(position: Vector3, unit_team: int = 0) -> BaseEntity:
	var body := StaticBody3D.new()
	body.set_script(BaseEntity)
	var entity := body as Node as BaseEntity
	entity.team = unit_team
	body.position = position
	body.collision_layer = 2
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	shape.shape = capsule
	shape.position = Vector3(0, 1, 0)
	body.add_child(shape)
	var components := Node.new()
	components.name = "Components"
	body.add_child(components)
	var selectable := SelectableComponent.new()
	selectable.root_entity = entity
	components.add_child(selectable)
	viewport.add_child(body)
	return entity


func _names() -> Array:
	return events.map(func(event: GameEvent) -> StringName: return event.name)


func test_click_selects_the_unit_under_the_cursor() -> void:
	var a := _soldier(Vector3(-4, 0, 0))
	_soldier(Vector3(4, 0, 0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	manager.select_at(camera.unproject_position(a.global_position + Vector3(0, 1, 0)))
	assert_array(manager.get_selected_ids()).contains_exactly([a.entity_id])
	assert_bool((a.get_component(SelectableComponent) as SelectableComponent).is_selected).is_true()
	assert_array(_names()).contains_exactly([GameEvents.ENTITY_SELECTED, GameEvents.SELECTION_CHANGED])
	assert_array(events[1].payload["selected"]).contains_exactly([a.entity_id])
	# Clicking empty ground deselects.
	manager.select_at(Vector2(5, 5))
	assert_array(manager.get_selected_ids()).is_empty()
	assert_bool((a.get_component(SelectableComponent) as SelectableComponent).is_selected).is_false()


func test_box_selects_own_team_in_registry_order() -> void:
	var a := _soldier(Vector3(-4, 0, 0))
	var enemy := _soldier(Vector3(0, 0, 0), 1)
	var b := _soldier(Vector3(4, 0, 0))
	var far := _soldier(Vector3(80, 0, 0))
	manager.select_in_rect(Rect2(Vector2.ZERO, Vector2(800, 600)).grow(-1.0))
	var ids := manager.get_selected_ids()
	assert_array(ids).contains_exactly([a.entity_id, b.entity_id])
	assert_bool(ids.has(enemy.entity_id)).is_false()
	assert_bool(ids.has(far.entity_id)).is_false()
	assert_bool(a.is_in_group(manager.get_team_group_name())).is_true()


func test_events_fire_once_per_actual_change() -> void:
	var a := _soldier(Vector3(-4, 0, 0))
	var b := _soldier(Vector3(4, 0, 0))
	manager.select_ids([a.entity_id, b.entity_id])
	assert_int(events.size()).is_equal(3)
	manager.select_ids([a.entity_id, b.entity_id])
	assert_int(events.size()).is_equal(3)
	events.clear()
	manager.select_ids([b.entity_id])
	assert_array(_names()).contains_exactly([GameEvents.ENTITY_DESELECTED, GameEvents.SELECTION_CHANGED])
	assert_int(events[0].subject).is_equal(a.entity_id)
	assert_bool(a.is_in_group(manager.get_team_group_name())).is_false()


func test_insertion_order_is_kept() -> void:
	var a := _soldier(Vector3(-4, 0, 0))
	var b := _soldier(Vector3(4, 0, 0))
	manager.select_ids([b.entity_id, a.entity_id])
	assert_array(manager.get_selected_ids()).contains_exactly([b.entity_id, a.entity_id])


func test_team_and_invalid_ids_are_filtered() -> void:
	var enemy := _soldier(Vector3(0, 0, 0), 1)
	manager.select_ids([enemy.entity_id, EntityId.INVALID, EntityId.pack(77, 1)])
	assert_array(manager.get_selected_ids()).is_empty()
	assert_int(events.size()).is_equal(0)


func test_a_despawned_unit_is_dropped_safely() -> void:
	var a := _soldier(Vector3(-4, 0, 0))
	var b := _soldier(Vector3(4, 0, 0))
	var a_id := a.entity_id
	manager.select_ids([a_id, b.entity_id])
	events.clear()
	a.free()
	assert_array(manager.get_selected_ids()).contains_exactly([b.entity_id])
	assert_array(_names()).contains_exactly([GameEvents.ENTITY_DESELECTED, GameEvents.SELECTION_CHANGED])
	assert_int(events[0].subject).is_equal(a_id)
	manager.clear_selection()
	assert_array(manager.get_selected_ids()).is_empty()


func test_a_listener_sees_the_selection_without_the_manager() -> void:
	var a := _soldier(Vector3(-4, 0, 0))
	var seen: Array = []
	channel.subscribe(func(event: GameEvent) -> void:
		if event.name == GameEvents.SELECTION_CHANGED:
			seen.assign(event.payload["selected"]))
	manager.select_ids([a.entity_id])
	assert_array(seen).contains_exactly([a.entity_id])
