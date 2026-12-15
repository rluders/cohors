extends GdUnitTestSuite
## M1-09: Command, CommandQueue, CommandValidator, and CommandManager dispatch (C-06, E-03).


class Recipient extends BaseEntity:
	var received: Array = []

	func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
		received.append([command, target, context])


var viewport: SubViewport
var camera: Camera3D
var registry: EntityRegistry
var manager: CommandManager
var selection: EventChannel
var orders: EventChannel
var order_log: Array[GameEvent] = []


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
	selection = EventChannel.new()
	orders = EventChannel.new()
	order_log.clear()
	orders.subscribe(func(event: GameEvent) -> void: order_log.append(event))
	manager = CommandManager.new()
	manager.selection_events = selection
	manager.order_events = orders
	manager.set_process(false)
	viewport.add_child(manager)


func after_test() -> void:
	remove_child(viewport)
	viewport.free()


func _unit(position: Vector3, unit_team: int = 0) -> Recipient:
	var body := StaticBody3D.new()
	body.set_script(Recipient)
	var unit := body as Node as Recipient
	unit.team = unit_team
	body.position = position
	body.collision_layer = 2
	var shape := CollisionShape3D.new()
	shape.shape = CapsuleShape3D.new()
	shape.position = Vector3(0, 1, 0)
	body.add_child(shape)
	viewport.add_child(body)
	return unit


func _ground() -> StaticBody3D:
	var ground := StaticBody3D.new()
	ground.add_to_group("surface")
	ground.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(100, 1, 100)
	shape.shape = box
	shape.position = Vector3(0, -0.5, 0)
	ground.add_child(shape)
	viewport.add_child(ground)
	return ground


func _select(ids: Array[int]) -> void:
	selection.emit(GameEvent.create(GameEvents.SELECTION_CHANGED, EntityId.INVALID, EntityId.INVALID, null, {"selected": ids}))


func _reasons() -> Array:
	return order_log.filter(func(e: GameEvent) -> bool: return e.name == GameEvents.ORDER_FAILED).map(
		func(e: GameEvent) -> String: return e.payload["reason"])


func test_commands_execute_in_enqueue_order() -> void:
	var unit := _unit(Vector3.ZERO)
	for x in 3:
		manager.enqueue(Command.create(Command.MOVE, 0, [unit.entity_id], EntityId.INVALID, Vector3(x, 0, 0)))
	assert_int(manager.queue.peek().sequence).is_equal(0)
	manager.dispatch()
	assert_array(unit.received.map(func(r: Array) -> Vector3: return r[1])).contains_exactly([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(2, 0, 0)])
	assert_bool(manager.queue.is_empty()).is_true()
	assert_int(order_log.size()).is_equal(3)


func test_dispatch_reaches_only_recorded_recipients() -> void:
	var a := _unit(Vector3(-2, 0, 0))
	var b := _unit(Vector3(2, 0, 0))
	_select([a.entity_id, b.entity_id] as Array[int])
	var wide := manager.build_command({})
	wide.type = Command.MOVE
	wide.target_position = Vector3(5, 0, 5)
	manager.enqueue(wide)
	var single := Command.create(Command.MOVE, 0, [a.entity_id], EntityId.INVALID, Vector3(1, 0, 1))
	manager.enqueue(single)
	# The selection changes before dispatch; the captured IDs still receive the wide order.
	_select([] as Array[int])
	assert_int(manager.queue.size()).is_equal(0)
	manager.enqueue(wide)
	manager.enqueue(single)
	_select([b.entity_id] as Array[int])
	manager.dispatch()
	assert_int(a.received.size()).is_equal(2)
	assert_int(b.received.size()).is_equal(1)


func test_invalid_commands_are_rejected_with_a_reason() -> void:
	var own := _unit(Vector3.ZERO)
	var enemy := _unit(Vector3(3, 0, 0), 1)
	var friend := _unit(Vector3(-3, 0, 0))
	manager.map_bounds = Rect2(-10, -10, 20, 20)
	var cases := {
		CommandValidator.REASON_NO_RECIPIENTS: Command.create(Command.MOVE, 0, [], EntityId.INVALID, Vector3.ZERO),
		CommandValidator.REASON_UNKNOWN_TYPE: Command.create(&"", 0, [own.entity_id]),
		CommandValidator.REASON_RECIPIENT_MISSING: Command.create(Command.MOVE, 0, [EntityId.pack(90, 1)], EntityId.INVALID, Vector3.ZERO),
		CommandValidator.REASON_RECIPIENT_NOT_OWNED: Command.create(Command.MOVE, 0, [enemy.entity_id], EntityId.INVALID, Vector3.ZERO),
		CommandValidator.REASON_TARGET_MISSING: Command.create(Command.ATTACK, 0, [own.entity_id], EntityId.pack(91, 1)),
		CommandValidator.REASON_TARGET_KIND: Command.create(Command.ATTACK, 0, [own.entity_id], friend.entity_id),
		CommandValidator.REASON_OUT_OF_BOUNDS: Command.create(Command.MOVE, 0, [own.entity_id], EntityId.INVALID, Vector3(50, 0, 0)),
	}
	for reason: String in cases:
		assert_str(manager.validator.validate(cases[reason], registry.view())).is_equal(reason)
		manager.enqueue(cases[reason])
	manager.dispatch()
	assert_array(_reasons()).contains_exactly(cases.keys())
	assert_int(own.received.size()).is_equal(0)
	assert_int(friend.received.size()).is_equal(0)
	# Valid attack and follow pass.
	assert_str(manager.validator.validate(Command.create(Command.ATTACK, 0, [own.entity_id], enemy.entity_id), registry.view())).is_empty()
	assert_str(manager.validator.validate(Command.create(Command.FOLLOW, 0, [own.entity_id], friend.entity_id), registry.view())).is_empty()


func test_a_dead_recipient_is_skipped_at_dispatch() -> void:
	var a := _unit(Vector3.ZERO)
	var b := _unit(Vector3(2, 0, 0))
	manager.enqueue(Command.create(Command.MOVE, 0, [a.entity_id, b.entity_id], EntityId.INVALID, Vector3.ZERO))
	a.free()
	manager.dispatch()
	assert_int(b.received.size()).is_equal(0)
	assert_array(_reasons()).contains_exactly([CommandValidator.REASON_RECIPIENT_MISSING])


func test_a_full_queue_is_reported() -> void:
	var unit := _unit(Vector3.ZERO)
	manager.queue.capacity = 2
	for i in 3:
		manager.enqueue(Command.create(Command.MOVE, 0, [unit.entity_id], EntityId.INVALID, Vector3.ZERO))
	assert_int(manager.queue.size()).is_equal(2)
	assert_array(_reasons()).contains_exactly([CommandManager.REASON_QUEUE_FULL])


func test_queue_clears_on_deselect_and_team_change() -> void:
	var unit := _unit(Vector3.ZERO)
	_select([unit.entity_id] as Array[int])
	manager.enqueue(Command.create(Command.MOVE, 0, [unit.entity_id], EntityId.INVALID, Vector3.ZERO))
	_select([] as Array[int])
	assert_bool(manager.queue.is_empty()).is_true()
	manager.enqueue(Command.create(Command.MOVE, 0, [unit.entity_id], EntityId.INVALID, Vector3.ZERO))
	manager.team = 1
	assert_bool(manager.queue.is_empty()).is_true()
	assert_int(manager.queue.team).is_equal(1)


func test_no_raycast_while_the_mouse_is_still() -> void:
	manager.set_process(true)
	for i in 5:
		await get_tree().process_frame
	assert_int(manager.pick_count).is_equal(0)


func test_right_click_issues_one_validated_order() -> void:
	_ground()
	var own := _unit(Vector3(-4, 0, 0))
	var enemy := _unit(Vector3(4, 0, 0), 1)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_select([own.entity_id] as Array[int])
	# Ground: one move.
	var move := manager.issue_at(camera.unproject_position(Vector3(0, 0, 6)))
	assert_str(move.type).is_equal(Command.MOVE)
	# Enemy: one attack.
	var attack := manager.issue_at(camera.unproject_position(enemy.global_position + Vector3(0, 1, 0)))
	assert_str(attack.type).is_equal(Command.ATTACK)
	assert_int(attack.target_id).is_equal(enemy.entity_id)
	# Nothing: an ORDER_FAILED instead of a silent no-op.
	manager.issue_at(Vector2(2, 2))
	assert_int(manager.pick_count).is_equal(3)
	manager.dispatch()
	assert_array(own.received.map(func(r: Array) -> String: return r[0])).contains_exactly(["move", "attack"])
	assert_object(own.received[1][1]).is_same(enemy)
	assert_array(_reasons()).contains_exactly([CommandValidator.REASON_UNKNOWN_TYPE])


func test_3d_sandbox_moves_a_selected_unit_through_the_queue() -> void:
	var scene: Node = (load("res://demo/sandbox/sandbox_3d.tscn") as PackedScene).instantiate()
	add_child(scene)
	for i in 3:
		await get_tree().physics_frame
	var selection_manager: SelectionManager = scene.find_children("*", "SelectionManager", true, false)[0]
	var command_manager: CommandManager = scene.find_children("*", "CommandManager", true, false)[0]
	var own: Array = scene.find_children("*", "UnitEntity", true, false).filter(
		func(unit: UnitEntity) -> bool: return unit.team == selection_manager.team)
	var soldier: UnitEntity = own[0]
	selection_manager.select_ids([soldier.entity_id] as Array[int])
	assert_array(command_manager.get_selection()).contains_exactly([soldier.entity_id])
	var camera := scene.get_viewport().get_camera_3d()
	var goal := soldier.global_position + Vector3(3, 0, 3)
	var command := command_manager.issue_at(camera.unproject_position(goal))
	assert_str(command.type).is_equal(Command.MOVE)
	command_manager.dispatch()
	# The demo Soldier's move state received the picked ground point.
	var target: Vector3 = soldier.state_machine.states["move"].target_position
	assert_float(Vector2(target.x, target.z).distance_to(Vector2(goal.x, goal.z))).is_less(1.0)
	remove_child(scene)
	scene.free()


func test_a_move_order_reaches_exactly_its_recipient_ids() -> void:
	var a := _unit(Vector3(-2, 0, 0))
	var b := _unit(Vector3(0, 0, 0))
	var bystander := _unit(Vector3(2, 0, 0))
	_select([a.entity_id, b.entity_id, bystander.entity_id] as Array[int])
	manager.enqueue(Command.create(Command.MOVE, 0, [a.entity_id, b.entity_id], EntityId.INVALID, Vector3(4, 0, 4)))
	manager.dispatch()
	assert_int(a.received.size()).is_equal(1)
	assert_int(b.received.size()).is_equal(1)
	assert_int(bystander.received.size()).is_equal(0)
	assert_array(order_log[0].payload["recipients"]).contains_exactly([a.entity_id, b.entity_id])


func test_rts_controller_follows_selection_and_order_channels() -> void:
	var controller := RTSController.new()
	controller.selection_events = selection
	controller.order_events = orders
	viewport.add_child(controller)
	var unit := _unit(Vector3.ZERO)
	_select([unit.entity_id] as Array[int])
	assert_array(controller.selected_ids).contains_exactly([unit.entity_id])
	manager.enqueue(Command.create(Command.MOVE, 0, [unit.entity_id], EntityId.INVALID, Vector3.ZERO))
	manager.dispatch()
	assert_str(controller.last_order.name).is_equal(GameEvents.ORDER_ISSUED)
	# No connection to a manager signal that nobody emits.
	for connection in controller.get_incoming_connections():
		assert_bool(connection["signal"].get_object() is SelectionManager or connection["signal"].get_object() is CommandManager).is_false()


func test_no_signals_autoload_remains() -> void:
	assert_bool(ProjectSettings.has_setting("autoload/Signals")).is_false()
	assert_bool(FileAccess.file_exists("res://addons/cohors/core/signals.gd")).is_false()
	assert_bool(get_tree().root.has_node("Signals")).is_false()
