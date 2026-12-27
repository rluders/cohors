extends GdUnitTestSuite
## M9-02 follow-up (#268): ContainmentBridge, and the selection, vision and attack adapters that drop
## contained entities through `containment`.

const MANAGER_SCENE := "res://addons/cohors/features/vision/vision_manager.tscn"
const BUNKER := 0x0000000100000064
const TRUCK := 0x0000000100000065
const A := 0x0000000100000001
const B := 0x0000000100000002

class Unit extends BaseEntity:
	pass

var bridge: ContainmentBridge
var anchor: Variant = null
var log: Array[String] = []
var _nodes: Array[Node] = []


func before_test() -> void:
	log.clear()
	bridge = ContainmentBridge.new()
	bridge.occupant_entered.connect(func(c: int, o: int) -> void: log.append("entered %d %d" % [c, o]))
	bridge.occupant_left.connect(func(c: int, o: int, kind: String, position: Variant) -> void:
		log.append("%s %d %d %s" % [kind, c, o, position]))
	bridge.container_destroyed.connect(func(c: int) -> void: log.append("container_destroyed %d" % c))


func after_test() -> void:
	for node in _nodes:
		if is_instance_valid(node):
			node.free()
	_nodes.clear()


# Bridge callbacks are methods: GDScript lambdas do not cross into C#.
func _anchor(_container: int) -> Variant:
	return anchor


func _passable(position: Vector3) -> bool:
	return position.x >= 0.0


func _accept(_container: int, occupant: int) -> bool:
	return occupant != B


func _add(node: Node) -> Node:
	add_child(node)
	_nodes.append(node)
	return node


func test_bridge_enters_exits_and_reports_failures() -> void:
	assert_bool(bridge.register_container(BUNKER, 1, false, false)).is_true()
	assert_bool(bridge.register_container(BUNKER, 1, false, false)).is_false()
	assert_str(bridge.enter(BUNKER, A)).is_empty()
	assert_str(bridge.enter(BUNKER, B)).is_equal("capacity_exceeded")
	assert_str(bridge.enter(TRUCK, B)).is_equal("unknown_container")
	assert_bool(bridge.is_spatial(A)).is_false()
	assert_bool(bridge.is_spatial(B)).is_true()
	assert_int(bridge.container_of(A)).is_equal(BUNKER)
	assert_array(bridge.get_occupants(BUNKER)).contains_exactly([A])
	assert_array(bridge.get_contained()).contains_exactly([A])
	assert_int(bridge.free_slots(BUNKER)).is_equal(0)
	assert_str(bridge.exit(A, Vector3(1, 0, 2))).is_empty()
	assert_str(bridge.exit(A, Vector3.ZERO)).is_equal("not_contained")
	assert_bool(bridge.is_spatial(A)).is_true()
	assert_array(log).contains_exactly(["entered %d %d" % [BUNKER, A], "exited %d %d %s" % [BUNKER, A, Vector3(1, 0, 2)]])


func test_bridge_transport_unloads_around_its_position_and_suspends_cargo() -> void:
	anchor = Vector2(10, 10)
	bridge.set_passable(_passable)
	bridge.register_transport(TRUCK, 2, 3.0, _anchor, true)
	bridge.enter(TRUCK, A)
	bridge.enter(TRUCK, B)
	assert_bool(bridge.is_suspended(A)).is_true()
	assert_str(bridge.exit(A, Vector3(20, 10, 0))).is_equal("exit_blocked")
	assert_str(bridge.exit(A, Vector3(11, 10, 0))).is_empty()
	anchor = Vector2(-1, 0)
	assert_str(bridge.exit(B, Vector3(-2, 0, 0))).is_equal("exit_blocked")
	# Destroying the transport loses the remaining cargo (destroy_occupants).
	assert_bool(bridge.notify_destroyed(TRUCK)).is_true()
	assert_array(log).contains(["container_destroyed %d" % TRUCK, "lost %d %d <null>" % [TRUCK, B]])
	assert_bool(bridge.is_contained(B)).is_false()


func test_bridge_garrison_keeps_occupants_active_and_ejects_at_the_exit_point() -> void:
	anchor = Vector3(5, 0, 0)
	bridge.set_acceptance(_accept)
	bridge.register_garrison(BUNKER, 2, 1.0, _anchor, false)
	assert_str(bridge.enter(BUNKER, B)).is_equal("rejected")
	assert_str(bridge.enter(BUNKER, A)).is_empty()
	assert_bool(bridge.is_suspended(A)).is_false()
	assert_str(bridge.exit(A, Vector3.ZERO)).is_equal("exit_blocked")
	assert_str(bridge.eject(A)).is_empty()
	assert_array(log).contains(["ejected %d %d %s" % [BUNKER, A, Vector3(5, 0, 0)]])


func test_despawn_event_removes_the_occupant() -> void:
	var channel := EventChannel.new()
	channel.warn_without_listeners = false
	bridge.register_container(BUNKER, 2, false, false)
	bridge.enter(BUNKER, A)
	assert_bool(bridge.bind_entity_events(channel)).is_true()
	channel.emit(GameEvent.create(GameEvents.ENTITY_DESPAWNED, A))
	assert_bool(bridge.is_contained(A)).is_false()
	assert_array(log).contains(["destroyed %d %d <null>" % [BUNKER, A]])
	bridge.unbind_entity_events()


func _selectable_unit(registry_parent: Node) -> BaseEntity:
	var entity := Node3D.new()
	entity.set_script(BaseEntity)
	var unit := entity as Node as BaseEntity
	unit.team = 0
	var components := Node.new()
	components.name = "Components"
	entity.add_child(components)
	var selectable := SelectableComponent.new()
	selectable.root_entity = unit
	components.add_child(selectable)
	registry_parent.add_child(entity)
	return unit


func test_selection_skips_contained_entities_and_drops_one_that_enters() -> void:
	_add(EntityRegistry.new())
	var manager := _add(SelectionManager.new()) as SelectionManager
	manager.set_process(false)
	manager.containment = bridge
	var a := _selectable_unit(_add(Node.new()))
	var b := _selectable_unit(_add(Node.new()))
	bridge.register_container(BUNKER, 2, false, false)
	bridge.enter(BUNKER, a.entity_id)
	manager.select_ids([a.entity_id, b.entity_id])
	assert_array(manager.get_selected_ids()).contains_exactly([b.entity_id])
	bridge.enter(BUNKER, b.entity_id)
	assert_array(manager.get_selected_ids()).is_empty()
	bridge.exit(a.entity_id, Vector3.ZERO)
	manager.select_ids([a.entity_id, b.entity_id])
	assert_array(manager.get_selected_ids()).contains_exactly([a.entity_id])
	manager.containment = null
	assert_bool(bridge.is_connected("occupant_entered", manager._on_occupant_entered)).is_false()


func _unit_with(team: int, position: Vector3, component: Node) -> UnitEntity:
	var unit := UnitEntity.new()
	unit.team = team
	unit.position = position
	var components := Node.new()
	components.name = "Components"
	unit.add_child(components)
	components.add_child(component)
	component.owner = unit
	_add(unit)
	return unit


func test_attack_refuses_a_contained_target() -> void:
	_add(EntityRegistry.new())
	var attack := AttackComponent.new()
	attack.attack_range = 10.0
	attack.cooldown = 0.0
	attack.containment = bridge
	_unit_with(0, Vector3.ZERO, attack)
	var health := DamageableComponent.new()
	health.max_health = 10
	var victim := _unit_with(1, Vector3(3, 0, 4), health)
	bridge.register_container(BUNKER, 1, false, false)
	bridge.enter(BUNKER, victim.entity_id)
	assert_str(attack.check_target(victim)).is_equal("target_missing")
	bridge.exit(victim.entity_id, Vector3(3, 0, 4))
	assert_str(attack.check_target(victim)).is_empty()


func test_vision_drops_contained_viewers_and_targets() -> void:
	_add(EntityRegistry.new())
	var manager := load(MANAGER_SCENE).instantiate() as VisionManager
	manager.fog_size = Vector2i(40, 40)
	manager.containment = bridge
	_add(manager)
	var viewer := Unit.new()
	viewer.team = 0
	viewer.sight_range = 4
	viewer.position = Vector3(5.5, 0, 5.5)
	_add(viewer)
	var enemy := Unit.new()
	enemy.team = 1
	enemy.sight_range = 1
	enemy.position = Vector3(6.5, 0, 5.5)
	_add(enemy)
	bridge.register_container(BUNKER, 2, false, false)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	# A garrisoned enemy is hidden.
	bridge.enter(BUNKER, enemy.entity_id)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	# A garrisoned viewer reveals nothing.
	bridge.enter(BUNKER, viewer.entity_id)
	manager.step_backend()
	assert_int(manager.get_fog_image().get_pixel(5, 5).r8).is_not_equal(255) # explored, not visible
	assert_bool(manager.get_viewers().is_empty()).is_true()
	# Both come back after they exit.
	bridge.exit(viewer.entity_id, Vector3(5.5, 0, 5.5))
	bridge.exit(enemy.entity_id, Vector3(6.5, 0, 5.5))
	manager.step_backend()
	assert_int(manager.get_fog_image().get_pixel(5, 5).r8).is_equal(255)
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()


# #492: every callback the bridge keeps must be a bound method; a lambda is refused and changes nothing.
func test_lambda_callbacks_are_refused() -> void:
	var accept := func(_c: int, _o: int) -> bool: return false
	var passable := func(_p: Vector3) -> bool: return false
	var anchor_lambda := func(_c: int) -> Variant: return Vector3.ZERO
	assert_error(func() -> void: assert_bool(bridge.set_acceptance(accept)).is_false()).is_push_error(
		"ContainmentBridge.set_acceptance: the acceptance must be a bound method on a live object, such as "
		+ "rules.can_enter; a GDScript lambda or a callable without a valid object cannot be called later, so it "
		+ "is refused")
	assert_error(func() -> void: assert_bool(bridge.set_passable(passable)).is_false()).is_push_error(
		"ContainmentBridge.set_passable: the passable check must be a bound method on a live object, such as "
		+ "navigation.is_passable; a GDScript lambda or a callable without a valid object cannot be called later, "
		+ "so it is refused")
	assert_error(func() -> void: assert_bool(bridge.register_transport(TRUCK, 1, 3.0, anchor_lambda, false)).is_false()) \
		.is_push_error("ContainmentBridge.register_transport: the position must be a bound method on a live object, "
		+ "such as truck.unload_point; a GDScript lambda or a callable without a valid object cannot be called "
		+ "later, so it is refused")
	assert_error(func() -> void: assert_bool(bridge.register_garrison(BUNKER, 1, 1.0, anchor_lambda, false)).is_false()) \
		.is_push_error("ContainmentBridge.register_garrison: the exit point must be a bound method on a live object, "
		+ "such as bunker.exit_point; a GDScript lambda or a callable without a valid object cannot be called "
		+ "later, so it is refused")
	assert_bool(bridge.is_container(TRUCK)).is_false()
	assert_bool(bridge.is_container(BUNKER)).is_false()
	# Nothing was kept: a garrison with bound callbacks accepts everyone and exits anywhere in range.
	anchor = Vector3(-5, 0, 0)
	assert_bool(bridge.register_garrison(BUNKER, 2, 1.0, _anchor, false)).is_true()
	assert_str(bridge.enter(BUNKER, B)).is_empty()
	assert_str(bridge.exit(B, Vector3(-5, 0, 0))).is_empty()
