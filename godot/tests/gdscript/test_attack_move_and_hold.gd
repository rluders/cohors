extends GdUnitTestSuite
## #340: attack-move and hold position through the public GDScript path. A + right click and H (InputMap
## actions) build ATTACK_MOVE and HOLD commands, Shift queues them, formations split a group attack-move into
## slots, CommandManager sends them to simulated units in one batch with one kind per row, Node recipients get
## them through `_on_command_issued`, the route markers draw attack-move legs in their own colour, the facade
## engages and resumes an attack-move, and TargetAcquisitionBridge takes the order modes.

## A Node entity that records the commands it receives.
class Recipient extends Node3D:
	var entity_id := EntityId.INVALID
	var team := 0
	var received: Array = []

	func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
		received.append([command, target, context.get("policy")])


var viewport: SubViewport
var camera: Camera3D
var sim: SimulationFacade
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
	camera.look_at_from_position(Vector3(0.0, 30.0, 30.0), Vector3.ZERO)
	viewport.add_child(EntityRegistry.new())
	var ground := StaticBody3D.new()
	ground.add_to_group("surface")
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(100, 1, 100)
	shape.shape = box
	shape.position = Vector3(0, -0.5, 0)
	ground.add_child(shape)
	viewport.add_child(ground)
	sim = SimulationFacade.new()
	sim.driver.set(&"Paused", true)
	viewport.add_child(sim)
	var profile := MovementProfile.new()
	profile.separation_weight = 0.0
	assert_bool(sim.prepare(profile)).is_true()
	selection = EventChannel.new()
	orders = EventChannel.new()
	order_log.clear()
	orders.subscribe(func(event: GameEvent) -> void: order_log.append(event))
	manager = CommandManager.new()
	manager.selection_events = selection
	manager.order_events = orders
	manager.simulation = sim
	manager.set_process(false)
	viewport.add_child(manager)
	await get_tree().physics_frame
	await get_tree().physics_frame


func after_test() -> void:
	_key(KEY_SHIFT, false)
	_key(KEY_A, false)
	if viewport != null:
		remove_child(viewport)
		viewport.free()


## Presses or releases a key as a real event, so the InputMap actions follow it.
func _key(keycode: Key, pressed: bool) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = keycode
	key.physical_keycode = keycode
	key.shift_pressed = pressed and keycode == KEY_SHIFT
	key.pressed = pressed
	Input.parse_input_event(key)
	Input.flush_buffered_events()
	return key


## A right click on the ground point (x, 0, z) with the given keys held, as the event the CommandManager receives.
func _right_click(point: Vector2, held: Array[Key] = []) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_RIGHT
	click.button_mask = MOUSE_BUTTON_MASK_RIGHT
	click.pressed = true
	click.position = camera.unproject_position(Vector3(point.x, 0.0, point.y))
	for key in held:
		_key(key, true)
	manager._unhandled_input(click)
	for key in held:
		_key(key, false)


## Presses H (hold_position), with Shift held when `shift`.
func _press_hold(shift: bool = false) -> void:
	if shift:
		_key(KEY_SHIFT, true)
	var key := InputEventKey.new()
	key.keycode = KEY_H
	key.physical_keycode = KEY_H
	key.shift_pressed = shift
	key.pressed = true
	assert_bool(key.is_action_pressed("hold_position")).is_true()
	manager._unhandled_input(key)
	if shift:
		_key(KEY_SHIFT, false)


func _select(ids: Array[int]) -> void:
	selection.emit(GameEvent.create(GameEvents.SELECTION_CHANGED, EntityId.INVALID, EntityId.INVALID, null, {"selected": ids}))


func _unit(at: Vector2) -> int:
	return sim.create_units(PackedVector2Array([at]))[0]


func _kinds(id: int) -> Array:
	return sim.get_orders(id).map(func(o: Dictionary) -> int: return o["kind"])


func _queued() -> Array[Command]:
	var queued: Array[Command] = []
	for command in manager.queue.drain_valid(manager.validator, manager._view()):
		queued.append(command)
	return queued


func test_a_plus_right_click_attack_moves_and_shift_queues_it() -> void:
	var id := _unit(Vector2.ZERO)
	_select([id] as Array[int])
	_right_click(Vector2(5, 0), [KEY_A] as Array[Key])
	_right_click(Vector2(5, 5), [KEY_A, KEY_SHIFT] as Array[Key])
	_right_click(Vector2(0, 5))
	var queued := _queued()
	assert_array(queued.map(func(c: Command) -> StringName: return c.type)).is_equal([Command.ATTACK_MOVE, Command.ATTACK_MOVE, Command.MOVE])
	assert_array(queued.map(func(c: Command) -> int: return c.policy)).is_equal(
		[Command.POLICY_REPLACE, Command.POLICY_APPEND, Command.POLICY_REPLACE])
	assert_float(Vector2(queued[0].target_position.x, queued[0].target_position.z).distance_to(Vector2(5, 0))).is_less(0.05)
	# The action decides, as for Shift: without the binding a right click is a plain order.
	_key(KEY_A, true)
	assert_str(String(manager.input_order_type())).is_equal(String(Command.ATTACK_MOVE))
	manager.attack_move_action = &"missing_attack_move_action"
	assert_str(String(manager.input_order_type())).is_equal(String(Command.MOVE))
	_key(KEY_A, false)


func test_an_attack_move_on_an_entity_goes_to_the_point_and_does_not_attack_it() -> void:
	var collider := Node3D.new()
	var command := manager.build_command({"collider": collider, "position": Vector3(3, 0, 4)}, Command.ATTACK_MOVE)
	collider.free()
	assert_str(String(command.type)).is_equal(String(Command.ATTACK_MOVE))
	assert_int(command.target_id).is_equal(EntityId.INVALID)
	assert_vector(command.target_position).is_equal(Vector3(3, 0, 4))


func test_h_holds_and_shift_h_holds_at_the_end_of_the_route() -> void:
	var id := _unit(Vector2.ZERO)
	var other := _unit(Vector2(0, 4))
	_select([id] as Array[int])
	_right_click(Vector2(20, 0))
	manager.dispatch()
	sim.step_once()
	_press_hold(true)
	manager.dispatch()
	sim.step_once()
	assert_array(_kinds(id)).is_equal([SimulationFacade.ORDER_KIND_MOVE, SimulationFacade.ORDER_KIND_HOLD])
	# A plain H replaces the route: the unit stops where it is and holds.
	_select([other] as Array[int])
	_right_click(Vector2(20, 4))
	manager.dispatch()
	for i in 15:
		sim.step_once()
	_press_hold()
	manager.dispatch()
	for i in 40:
		sim.step_once()
	var held := sim.get_position(other)
	for i in 60:
		sim.step_once()
	assert_float(sim.get_position(other).distance_to(held)).is_less(0.01)
	assert_float(held.x).is_less(19.0)
	assert_array(_kinds(other)).is_equal([SimulationFacade.ORDER_KIND_HOLD])
	assert_int(sim.get_orders(other)[0]["state"]).is_equal(SimulationFacade.ORDER_STATE_ACTIVE)
	# No selection, no hold.
	_select([] as Array[int])
	_press_hold()
	assert_bool(manager.queue.is_empty()).is_true()


func test_orders_of_every_kind_reach_the_world_in_one_batch_with_one_kind_per_row() -> void:
	var ids: Array[int] = []
	for x in [0.0, 2.0, 4.0]:
		ids.append(_unit(Vector2(x, 0)))
	var layout := FormationLayout.new()
	layout.kind = FormationLayout.Kind.LINE
	manager.formation = layout
	_select(ids)
	_right_click(Vector2(2, -10), [KEY_A] as Array[Key])
	assert_int(manager.queue.size()).is_equal(1)
	assert_int(manager.queue.command_count()).is_equal(3)
	manager.issue_hold(Command.POLICY_APPEND)
	manager.dispatch()
	assert_int(manager.sim_batch_count).is_equal(1)
	sim.step_once()
	var slot_targets := {}
	for id in ids:
		assert_array(_kinds(id)).is_equal([SimulationFacade.ORDER_KIND_ATTACK_MOVE, SimulationFacade.ORDER_KIND_HOLD])
		slot_targets[sim.get_orders(id)[0]["target"]] = true
	# Each unit has its own formation slot.
	assert_int(slot_targets.size()).is_equal(3)


func test_node_recipients_get_attack_move_and_hold() -> void:
	var registry := EntityRegistry.find_for(manager)
	var unit := Recipient.new()
	viewport.add_child(unit)
	unit.entity_id = registry.register(unit)
	_select([unit.entity_id] as Array[int])
	_right_click(Vector2(3, 3), [KEY_A, KEY_SHIFT] as Array[Key])
	_press_hold()
	manager.dispatch()
	assert_int(unit.received.size()).is_equal(2)
	assert_str(unit.received[0][0]).is_equal("attack_move")
	assert_float(Vector2(unit.received[0][1].x, unit.received[0][1].z).distance_to(Vector2(3, 3))).is_less(0.05)
	assert_int(unit.received[0][2]).is_equal(Command.POLICY_APPEND)
	assert_array(unit.received[1]).is_equal(["hold", null, Command.POLICY_REPLACE])


func test_the_validator_checks_attack_move_like_move() -> void:
	var id := _unit(Vector2.ZERO)
	var view := manager._view()
	var no_point := Command.create(Command.ATTACK_MOVE, 0, [id] as Array[int])
	assert_str(manager.validator.validate(no_point, view)).is_equal(CommandValidator.REASON_TARGET_KIND)
	manager.map_bounds = Rect2(-10, -10, 20, 20)
	var outside := Command.create(Command.ATTACK_MOVE, 0, [id] as Array[int], EntityId.INVALID, Vector3(50, 0, 0))
	assert_str(manager.validator.validate(outside, view)).is_equal(CommandValidator.REASON_OUT_OF_BOUNDS)
	var inside := Command.create(Command.ATTACK_MOVE, 0, [id] as Array[int], EntityId.INVALID, Vector3(5, 0, 0))
	assert_str(manager.validator.validate(inside, view)).is_empty()
	assert_str(manager.validator.validate(Command.create(Command.HOLD, 0, [id] as Array[int]), view)).is_empty()
	var attack := Command.create(Command.ATTACK, 0, [id] as Array[int], id)
	assert_str(manager.validator.validate(attack, view)).is_equal(CommandValidator.REASON_UNSUPPORTED_FOR_SIMULATED)


func test_route_markers_draw_attack_move_legs_in_their_own_colour() -> void:
	var markers_2d := RouteMarkers2D.new()
	markers_2d.simulation = sim
	markers_2d.selection_events = selection
	markers_2d.order_events = orders
	viewport.add_child(markers_2d)
	var markers_3d := RouteMarkers3D.new()
	markers_3d.simulation = sim
	markers_3d.selection_events = selection
	markers_3d.order_events = orders
	viewport.add_child(markers_3d)
	var id := _unit(Vector2.ZERO)
	_select([id] as Array[int])
	_right_click(Vector2(5, 0))
	_right_click(Vector2(5, 5), [KEY_A, KEY_SHIFT] as Array[Key])
	_press_hold(true)
	manager.dispatch()
	sim.step_once()
	sim.emit_order_events(orders)
	await get_tree().process_frame
	await get_tree().process_frame
	# The hold closes the route but has no target: two waypoints, the second an attack-move leg.
	var route: Dictionary = markers_2d.markers.routes[0]
	assert_array(Array(route["kinds"])).is_equal([SimulationFacade.ORDER_KIND_MOVE, SimulationFacade.ORDER_KIND_ATTACK_MOVE])
	assert_int(markers_2d.markers.marker_count()).is_equal(2)
	assert_object(markers_2d.leg_line_color(route, 0)).is_equal(markers_2d.line_color)
	assert_object(markers_2d.leg_line_color(route, 1)).is_equal(markers_2d.attack_move_line_color)
	assert_object(markers_2d.leg_marker_color(route, 1)).is_equal(markers_2d.attack_move_marker_color)
	assert_bool(markers_2d.attack_move_line_color != markers_2d.line_color).is_true()
	assert_array(markers_3d.label_colors()).is_equal([markers_3d.marker_color, markers_3d.attack_move_marker_color])
	assert_array(markers_3d.label_texts()).is_equal(["1", "2"])


func test_the_facade_engages_and_resumes_an_attack_move() -> void:
	var id := _unit(Vector2.ZERO)
	var row := PackedInt32Array([0, 1])
	var ids := PackedInt64Array([id])
	assert_bool(sim.submit_move_orders(ids, row, PackedVector2Array([Vector2(30, 0)]), PackedInt32Array(),
		PackedInt32Array([SimulationFacade.ORDER_KIND_ATTACK_MOVE]))).is_true()
	for i in 10:
		sim.step_once()
	var stood := sim.get_position(id)
	assert_bool(sim.submit_engage_orders(ids, row, PackedVector2Array([stood]))).is_true()
	for i in 200:
		sim.step_once()
	assert_float(sim.get_position(id).distance_to(stood)).is_less(1.0)
	assert_array(_kinds(id)).is_equal([SimulationFacade.ORDER_KIND_ATTACK_MOVE])
	assert_bool(sim.submit_resume_orders(ids, row)).is_true()
	for i in 600:
		sim.step_once()
	assert_float(sim.get_position(id).distance_to(Vector2(30, 0))).is_less(1.0)
	assert_array(sim.get_orders(id)).is_empty()
	# Engaging a unit that is not attack-moving is refused by the world.
	sim.drain_order_events()
	sim.submit_engage_orders(ids, row, PackedVector2Array([Vector2.ZERO]))
	sim.step_once()
	var events := sim.drain_order_events()
	assert_array(Array(events["kinds"])).is_equal([SimulationFacade.EVENT_REJECTED])
	assert_array(Array(events["reasons"])).is_equal(["not_attack_moving"])
	assert_array(Array(events["commands"])).is_equal([SimulationFacade.COMMAND_KIND_ENGAGE])


func test_an_unknown_order_kind_submits_nothing() -> void:
	var id := _unit(Vector2.ZERO)
	var ok: bool = sim.submit_move_orders(PackedInt64Array([id]), PackedInt32Array([0, 1]), PackedVector2Array([Vector2(3, 0)]),
		PackedInt32Array(), PackedInt32Array([SimulationFacade.COMMAND_KIND_ENGAGE]))
	assert_bool(ok).is_false()
	sim.step_once()
	assert_array(sim.get_orders(id)).is_empty()


func test_the_acquisition_bridge_takes_the_order_modes() -> void:
	var bridge := TargetAcquisitionBridge.new()
	bridge.reveal_all()
	var unit := EntityId.pack(1, 1)
	var enemy := EntityId.pack(2, 1)
	bridge.set_targets(PackedInt64Array([unit, enemy]), PackedVector2Array([Vector2.ZERO, Vector2(4, 0)]),
		PackedInt32Array([0, 1]), PackedInt32Array())
	bridge.scan_interval = 1
	assert_bool(bridge.set_unit(unit, {"range": 5.0, "stance": UnitStances.Stance.PASSIVE})).is_true()
	assert_int(bridge.step(0)["actions"][0]).is_equal(UnitStances.Action.IDLE)
	assert_bool(bridge.set_order_mode(unit, UnitStances.Order.ATTACK_MOVE)).is_true()
	assert_int(bridge.get_order_mode(unit)).is_equal(UnitStances.Order.ATTACK_MOVE)
	var step := bridge.step(1)
	assert_int(step["actions"][0]).is_equal(UnitStances.Action.ATTACK)
	assert_int(step["targets"][0]).is_equal(enemy)
	# The order ends: the passive stance is back.
	assert_bool(bridge.set_order_mode(unit, UnitStances.Order.NONE)).is_true()
	assert_int(bridge.get_stance(unit)).is_equal(UnitStances.Stance.PASSIVE)
	assert_int(bridge.step(2)["actions"][0]).is_equal(UnitStances.Action.IDLE)
	assert_int(bridge.get_order_mode(EntityId.pack(9, 1))).is_equal(-1)
