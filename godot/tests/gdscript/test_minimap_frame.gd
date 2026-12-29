extends GdUnitTestSuite
## #416: the HUD minimap frame. A left click or drag on its Minimap pans the camera; a right click issues the
## current order at the point the Minimap's own conversion (local_to_world) gives, through the CommandManager:
## the targeted order while targeting, Shift appending, A making an attack-move. MinimapFrameModel pings attack
## alerts (E-04) on the local team's entities, throttled per place and time, and the pings expire. The frame
## stops the mouse, does nothing per frame and takes its look from the theme.

const FRAME_SCENE := "res://addons/cohors/ui/minimap_frame/minimap_frame.tscn"
const MANAGER_SCENE := "res://addons/cohors/features/vision/vision_manager.tscn"
const TEAM := 0

## A unit the CommandManager orders: it records each `_on_command_issued`.
class Unit extends Node3D:
	var entity_id := EntityId.INVALID
	var team := 0
	var orders: Array = []
	func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
		orders.append([command, target, context.get("policy")])

class Unit2D extends Node2D:
	var entity_id := EntityId.INVALID
	var team := 0
	var orders: Array = []
	func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
		orders.append([command, target, context.get("policy")])

## A camera rig that records where it was asked to centre, and does not move by itself.
class FakeRig extends CameraController:
	var centered: Array[Vector3] = []
	func _ready() -> void:
		pass
	func _process(_delta: float) -> void:
		pass
	func center_on(point: Vector3) -> void:
		centered.append(point)

var registry: EntityRegistry
var manager: VisionManager
var commands: CommandManager
var selection_channel: EventChannel
var orders_channel: EventChannel
var combat: EventChannel
var now := 0


func before_test() -> void:
	now = 0
	registry = auto_free(EntityRegistry.new())
	add_child(registry)
	manager = auto_free(load(MANAGER_SCENE).instantiate())
	manager.fog_size = Vector2i(40, 40)
	add_child(manager)
	selection_channel = EventChannel.new()
	selection_channel.warn_without_listeners = false
	orders_channel = EventChannel.new()
	orders_channel.warn_without_listeners = false
	combat = EventChannel.new()
	combat.domain = &"combat"
	combat.warn_without_listeners = false
	commands = auto_free(CommandManager.new())
	commands.team = TEAM
	commands.selection_events = selection_channel
	commands.order_events = orders_channel
	add_child(commands)
	commands.set_process(false)  # the tests dispatch
	commands.set_process_unhandled_input(false)


func after_test() -> void:
	for action in [&"queue_order", &"attack_move"]:
		if InputMap.has_action(action):
			Input.action_release(action)


func _context() -> HudContext:
	var hud: HudContext = auto_free(HudContext.new())
	hud.bind({"commands": commands, "combat_channel": combat, "local_team": TEAM})
	add_child(hud)
	return hud


func _frame(hud: HudContext, camera: Node = null) -> MinimapFrame:
	var frame: MinimapFrame = load(FRAME_SCENE).instantiate()
	frame.vision_manager = manager
	frame.camera = camera
	frame.minimap_size = Vector2(100, 100)
	frame.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	hud.add_child(frame)
	frame.model.clock = func() -> int: return now
	return frame


## A rig at (20, 0, 20) with its camera 10 above, looking straight down.
func _rig() -> FakeRig:
	var rig := FakeRig.new()
	var lens := Camera3D.new()
	lens.position = Vector3(0, 10, 0)
	lens.rotation_degrees = Vector3(-90, 0, 0)
	rig.add_child(lens)
	rig.camera = lens
	rig.position = Vector3(20, 0, 20)
	add_child(rig)
	return auto_free(rig)


func _unit(at := Vector3(5, 0, 5), team := TEAM) -> Unit:
	var unit: Unit = auto_free(Unit.new())
	unit.team = team
	unit.position = at
	add_child(unit)
	unit.entity_id = registry.register(unit)
	return unit


func _select(ids: Array[int]) -> void:
	selection_channel.emit(GameEvent.create(GameEvents.SELECTION_CHANGED, EntityId.INVALID, EntityId.INVALID, null,
		{"selected": ids}))


func _press(frame: MinimapFrame, at: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = true
	event.position = at
	frame.minimap._gui_input(event)


func _drag(frame: MinimapFrame, at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.position = at
	frame.minimap._gui_input(event)


func _hit(id: int, event_name := GameEvents.DAMAGE_APPLIED) -> void:
	combat.emit(GameEvent.create(event_name, id, EntityId.INVALID, null, {"amount": 3, "layer": 0, "remaining": 1}))


# --- Clicks and orders --------------------------------------------------------------------------------------

func test_the_frame_wraps_the_minimap_and_passes_its_sources_on() -> void:
	var rig := _rig()
	var frame := _frame(_context(), rig)
	await get_tree().process_frame
	assert_object(frame.minimap).is_not_null()
	assert_object(frame.minimap.vision_manager).is_same(manager)
	assert_object(frame.minimap.camera).is_same(rig)
	assert_vector(frame.minimap.size).is_equal(Vector2(100, 100))
	assert_int(frame.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)


func test_left_click_and_drag_pan_the_camera_and_order_nothing() -> void:
	var rig := _rig()
	var frame := _frame(_context(), rig)
	await get_tree().process_frame
	var unit := _unit()
	_select([unit.entity_id] as Array[int])
	_press(frame, Vector2(25, 50))
	_drag(frame, Vector2(75, 25))
	var first := frame.minimap.local_to_world(Vector2(25, 50))
	var second := frame.minimap.local_to_world(Vector2(75, 25))
	assert_array(rig.centered).is_equal([Vector3(first.x, 0, first.y), Vector3(second.x, 0, second.y)])
	assert_array(rig.centered).is_equal([Vector3(10, 0, 20), Vector3(30, 0, 10)])
	commands.dispatch()
	assert_array(unit.orders).is_empty()


func test_right_click_moves_the_selection_to_the_minimap_point_in_3d() -> void:
	var rig := _rig()
	var frame := _frame(_context(), rig)
	await get_tree().process_frame
	frame.minimap.ground_height = 0.5
	var unit := _unit()
	_select([unit.entity_id] as Array[int])
	_press(frame, Vector2(50, 75), MOUSE_BUTTON_RIGHT)
	commands.dispatch()
	var plane := frame.minimap.local_to_world(Vector2(50, 75))
	assert_array(unit.orders).is_equal([["move", Vector3(plane.x, 0.5, plane.y), Command.POLICY_REPLACE]])
	assert_array(unit.orders).is_equal([["move", Vector3(20, 0.5, 30), Command.POLICY_REPLACE]])
	assert_array(rig.centered).is_empty()


func test_right_click_in_2d_orders_to_the_plane_point() -> void:
	var camera_2d: CameraController2D = auto_free(CameraController2D.new())
	camera_2d.edge_scroll_enabled = false
	add_child(camera_2d)
	var frame := _frame(_context(), camera_2d)
	await get_tree().process_frame
	var unit: Unit2D = auto_free(Unit2D.new())
	add_child(unit)
	unit.entity_id = registry.register(unit)
	_select([unit.entity_id] as Array[int])
	_press(frame, Vector2(25, 50), MOUSE_BUTTON_RIGHT)
	commands.dispatch()
	assert_array(unit.orders).is_equal([["move", frame.minimap.local_to_world(Vector2(25, 50)), Command.POLICY_REPLACE]])
	assert_vector(camera_2d.position).is_equal(Vector2.ZERO)


func test_shift_appends_and_attack_move_holds_through_the_command_manager() -> void:
	var frame := _frame(_context(), _rig())
	await get_tree().process_frame
	var unit := _unit()
	_select([unit.entity_id] as Array[int])
	Input.action_press(&"queue_order")
	_press(frame, Vector2(50, 50), MOUSE_BUTTON_RIGHT)
	Input.action_release(&"queue_order")
	Input.action_press(&"attack_move")
	_press(frame, Vector2(10, 10), MOUSE_BUTTON_RIGHT)
	Input.action_release(&"attack_move")
	commands.dispatch()
	assert_array(unit.orders).is_equal([
		["move", Vector3(20, 0, 20), Command.POLICY_APPEND],
		["attack_move", Vector3(4, 0, 4), Command.POLICY_REPLACE],
	])


func test_right_click_while_targeting_issues_the_targeted_order_and_ends_it() -> void:
	var frame := _frame(_context(), _rig())
	await get_tree().process_frame
	var unit := _unit()
	_select([unit.entity_id] as Array[int])
	assert_bool(commands.begin_targeting(Command.ATTACK_MOVE)).is_true()
	# A left click pans and keeps the targeting; the right click is the order.
	_press(frame, Vector2(90, 90))
	assert_bool(commands.is_targeting()).is_true()
	Input.action_press(&"queue_order")
	_press(frame, Vector2(25, 75), MOUSE_BUTTON_RIGHT)
	Input.action_release(&"queue_order")
	assert_bool(commands.is_targeting()).is_false()
	commands.dispatch()
	assert_array(unit.orders).is_equal([["attack_move", Vector3(10, 0, 30), Command.POLICY_APPEND]])


func test_issue_targeted_hit_without_targeting_issues_nothing() -> void:
	var unit := _unit()
	_select([unit.entity_id] as Array[int])
	assert_array(commands.issue_targeted_hit({"position": Vector3(1, 0, 1)})).is_empty()
	commands.dispatch()
	assert_array(unit.orders).is_empty()


func test_without_a_command_manager_a_right_click_warns_and_orders_nothing() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	add_child(hud)
	var frame := _frame(hud, _rig())
	await get_tree().process_frame  # the deferred bind
	_press(frame, Vector2(50, 50), MOUSE_BUTTON_RIGHT)
	assert_array(Array(hud.warnings)).contains(
		["MinimapFrame: the HudContext has no commands; set it on the context or with bind({\"commands\": ...})."])
	assert_int(hud.warnings.size()).is_equal(2)  # commands and combat_channel, once each


# --- Attack alerts ------------------------------------------------------------------------------------------

func test_a_hit_on_an_own_unit_pings_its_place_and_an_enemy_hit_does_not() -> void:
	var frame := _frame(_context(), _rig())
	await get_tree().process_frame
	var own := _unit(Vector3(5, 0, 6))
	var enemy := _unit(Vector3(30, 0, 30), 1)
	var alerts: Array = []
	frame.model.alerted.connect(func(at: Vector2, id: int) -> void: alerts.append([at, id]))
	_hit(enemy.entity_id)
	assert_int(frame.model.ping_count()).is_equal(0)
	_hit(own.entity_id)
	assert_array(Array(frame.model.get_pings())).is_equal([Vector2(5, 6)])
	assert_array(alerts).is_equal([[Vector2(5, 6), own.entity_id]])


func test_the_throttle_holds_hits_near_a_recent_alert_until_the_interval_passes() -> void:
	var frame := _frame(_context(), _rig())
	frame.alert_interval = 8.0
	frame.alert_radius = 10.0
	frame.ping_duration = 3.0
	await get_tree().process_frame
	var first := _unit(Vector3(5, 0, 5))
	var near := _unit(Vector3(12, 0, 5))
	var far := _unit(Vector3(30, 0, 30))
	_hit(first.entity_id)
	now = 1000
	_hit(first.entity_id)
	_hit(near.entity_id, GameEvents.DAMAGE_ABSORBED)  # 7 units away: same place
	assert_int(frame.model.ping_count()).is_equal(1)
	_hit(far.entity_id)  # another place alerts at once
	assert_int(frame.model.ping_count()).is_equal(2)
	now = 7999
	_hit(near.entity_id)
	assert_int(frame.model.ping_count()).is_equal(2)
	now = 8000  # the first alert's interval is over
	_hit(near.entity_id)
	assert_array(Array(frame.model.get_pings())).is_equal([Vector2(5, 5), Vector2(30, 30), Vector2(12, 5)])


func test_team_of_decides_whose_units_alert() -> void:
	var hud := _context()
	var frame := _frame(hud, _rig())
	await get_tree().process_frame
	var unit := _unit(Vector3(5, 0, 5), 1)  # its `team` says enemy, team_of says ours
	hud.bind({"team_of": func(_id: int) -> int: return TEAM})
	_hit(unit.entity_id)
	assert_int(frame.model.ping_count()).is_equal(1)


func test_pings_expire_after_their_duration() -> void:
	var frame := _frame(_context(), _rig())
	frame.ping_duration = 3.0
	await get_tree().process_frame
	var a := _unit(Vector3(5, 0, 5))
	var b := _unit(Vector3(30, 0, 30))
	_hit(a.entity_id)
	now = 1000
	_hit(b.entity_id)
	assert_int(frame.model.next_expiry()).is_equal(2000)
	now = 2999
	frame.model.expire()
	assert_int(frame.model.ping_count()).is_equal(2)
	now = 3000
	frame.model.expire()
	assert_array(Array(frame.model.get_pings())).is_equal([Vector2(30, 30)])
	now = 4000
	frame.model.expire()
	assert_int(frame.model.ping_count()).is_equal(0)
	assert_int(frame.model.next_expiry()).is_equal(-1)


func test_the_frame_timer_removes_a_ping_without_processing() -> void:
	var frame := _frame(_context(), _rig())
	frame.ping_duration = 0.1
	await get_tree().process_frame
	frame.model.clock = Time.get_ticks_msec
	var unit := _unit(Vector3(5, 0, 5))
	_hit(unit.entity_id)
	assert_int(frame.model.ping_count()).is_equal(1)
	await get_tree().create_timer(0.3).timeout
	assert_int(frame.model.ping_count()).is_equal(0)


## A ping keeps only a place: the unit that was hit can be destroyed or freed while it shows.
func test_a_unit_destroyed_while_its_ping_shows_leaves_nothing_behind() -> void:
	var frame := _frame(_context(), _rig())
	await get_tree().process_frame
	var unit := _unit(Vector3(5, 0, 5))
	var id := unit.entity_id
	_hit(id)
	combat.emit(GameEvent.create(GameEvents.ENTITY_DESTROYED, id))
	unit.free()
	assert_array(Array(frame.model.get_pings())).is_equal([Vector2(5, 5)])
	frame.minimap.find_child("Pings").queue_redraw()
	await get_tree().process_frame
	_hit(id)  # a hit on an id that no longer resolves: no alert, no error
	now = 4000
	frame.model.expire()
	assert_int(frame.model.ping_count()).is_equal(0)


func test_alerts_off_needs_no_combat_channel_and_pings_nothing() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	hud.bind({"commands": commands, "combat_channel": combat})
	add_child(hud)
	var frame: MinimapFrame = load(FRAME_SCENE).instantiate()
	frame.vision_manager = manager
	frame.show_alerts = false
	hud.add_child(frame)
	var unit := _unit()
	_hit(unit.entity_id)
	assert_int(frame.model.ping_count()).is_equal(0)
	assert_array(Array(hud.warnings)).is_empty()


func test_release_stops_alerts_and_clears_pings() -> void:
	var frame := _frame(_context(), _rig())
	await get_tree().process_frame
	var unit := _unit()
	_hit(unit.entity_id)
	frame.get_parent().remove_child(frame)
	assert_int(frame.model.ping_count()).is_equal(0)
	_hit(unit.entity_id)
	assert_int(frame.model.ping_count()).is_equal(0)
	frame.free()


# --- Look and per-frame work --------------------------------------------------------------------------------

## A theme swap changes the pings' and the footprint's look and nothing else.
func test_a_theme_swap_restyles_the_pings_and_the_footprint_only() -> void:
	var hud := _context()
	var frame := _frame(hud, _rig())
	await get_tree().process_frame
	var unit := _unit(Vector3(5, 0, 5))
	_hit(unit.entity_id)
	var pings := frame.minimap.find_child("Pings") as Control
	var default_theme: Theme = load(HudContext.DEFAULT_THEME)
	assert_that(pings.get_theme_color(&"ping_color")).is_equal(default_theme.get_color(&"ping_color", &"HudMinimapPing"))
	assert_that(frame.minimap.footprint_color).is_equal(default_theme.get_color(&"footprint_color", &"HudMinimapPing"))
	var other := Theme.new()
	other.set_type_variation(&"HudMinimapPing", &"Control")
	other.set_color(&"ping_color", &"HudMinimapPing", Color.GREEN)
	other.set_color(&"footprint_color", &"HudMinimapPing", Color.MAGENTA)
	hud.theme = other
	await get_tree().process_frame
	assert_that(pings.get_theme_color(&"ping_color")).is_equal(Color.GREEN)
	assert_that(frame.minimap.footprint_color).is_equal(Color.MAGENTA)
	assert_array(Array(frame.model.get_pings())).is_equal([Vector2(5, 5)])
	assert_object(frame.minimap.camera).is_not_null()


## The frame does no work per frame and allocates no objects for throttled hits.
func test_no_per_frame_work_or_allocation() -> void:
	var frame := _frame(_context(), _rig())
	await get_tree().process_frame
	assert_bool(frame.is_processing()).is_false()
	assert_bool(frame.is_physics_processing()).is_false()
	var unit := _unit(Vector3(5, 0, 5))
	_hit(unit.entity_id)
	var event := GameEvent.create(GameEvents.DAMAGE_APPLIED, unit.entity_id, EntityId.INVALID, null, {"amount": 1})
	for i in 30:
		await get_tree().process_frame
	var objects := Performance.get_monitor(Performance.OBJECT_COUNT)
	var nodes := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	for i in 200:
		combat.emit(event)
	assert_float(Performance.get_monitor(Performance.OBJECT_COUNT)).is_less_equal(objects)
	assert_float(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)).is_equal(nodes)
	assert_int(frame.model.ping_count()).is_equal(1)
