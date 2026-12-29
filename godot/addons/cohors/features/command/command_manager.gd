@tool
@icon("res://addons/cohors/icons/command_manager.svg")
extends BaseManager
class_name CommandManager
## Builds commands from player input, queues them per team, validates them, and dispatches each to
## its recorded recipient IDs (C-06, M1-09). The target is picked once, when the command action is
## pressed; there is no hover raycast. The current selection comes from SELECTION_CHANGED on
## `selection_events`, so the manager needs no reference to the SelectionManager. Accepted commands
## emit ORDER_ISSUED and rejected ones ORDER_FAILED with a reason (E-03) on `order_events`.
##
## Recipients must implement `_on_command_issued(command: String, target: Variant, context:
## Dictionary)`; target is the position for MOVE and ATTACK_MOVE, the target entity for ATTACK and FOLLOW,
## and null for STOP and HOLD. A command with a payload (formation slot, targeting payload) passes it as
## `context.payload`.
##
## With a `formation` layout, a MOVE for two or more units becomes a group order (M3-07):
## FormationAssignment places the units in the layout's slots around the picked point, and the
## manager queues one MOVE per slot with exactly one recipient, so each slot target reaches only its
## unit. The slot orders enter the queue as one batch, so a group order takes one place of
## `queue_capacity` whatever its size; each of them is still validated and dispatched on its own.
##
## Simulated units (M4-06, C-12): with a `simulation` set, recipients that are live simulated units are
## validated against the world's read view and ordered through SimulationFacade.submit_move_orders. All
## the commands one dispatch accepts reach the world in one batch: a selection-wide order is one row
## with every recipient ID, a per-slot formation order is one row per slot. Node entities keep the
## `_on_command_issued` call, so special units and simulated crowds share one command path. MOVE,
## ATTACK_MOVE, HOLD and STOP are carried to simulated units; ATTACK and FOLLOW have no simulation executor
## before M6.
##
## Order queues (M8-02): a MOVE carries a `policy` (Command.POLICY_*): replace (default, the immediate
## order), append behind the unit's current orders, or interrupt the active one. STOP cancels the
## active and pending orders. The simulation owns the queues; the command only requests the change, in
## the same one batch per dispatch (policies travel as one array, one entry per row).
##
## Waypoints (#311): a `command` press with `queue_action` held (Shift in the demo project) issues the
## MOVE with POLICY_APPEND, so the order joins the end of each recipient's route; without it the MOVE
## replaces the route (POLICY_REPLACE). A group order keeps its formation slots when appended, and the
## formation faces from where the routes end, not from where the units stand. The world's per-unit queue
## capacity (SimulationConfig.MaxQueuedOrders) refuses an append past it with ORDER_FAILED (queue_full).
##
## Attack-move and hold (#340): a `command` press with `attack_move_action` held (A in the demo project)
## issues an ATTACK_MOVE to the picked point instead of a MOVE, ATTACK or FOLLOW, also when the click lands
## on an entity; it takes formation slots and the queue policy like a MOVE. A `hold_action` press (H) issues
## a HOLD for the selection, appended with `queue_action` held. Simulated units take both as orders
## (SimulationFacade.ORDER_KIND_ATTACK_MOVE / ORDER_KIND_HOLD) in the same one batch per dispatch as their
## MOVEs, one kind per row; Node entities get `_on_command_issued("attack_move", position, context)` and
## `_on_command_issued("hold", null, context)`.
##
## Targeting (#408): `begin_targeting(order_type, payload)` lets a button start an order that needs a target
## (MOVE, ATTACK_MOVE or ABILITY). While it lasts, the next `select` press that reaches the world (left
## click) issues that order at the clicked point or entity through `issue_hit`, so it takes the queue policy
## of the held modifiers (Shift appends), the formation, the validation and the one batch per dispatch of
## a right-click order, and the simulation's command log records the same rows: a replay is unchanged. A
## `command` press (right click) or `cancel_targeting_action` (Esc) cancels instead; either way targeting
## ends and `targeting_changed` reports it. The input is read in `_unhandled_input`, so a click a control
## handled (a HUD button) neither fires nor ends it (#383). The manager takes the click before the
## SelectionManager only when it comes after it in the tree (later nodes get unhandled input first), as in
## the demos. `targeting_cursors` can show a cursor per order type while targeting. A point order the
## picking misses (no collider under the cursor) goes to the ground point under it
## (`Picking.screen_to_world`), so targeting also works on a map without ground colliders.
##
## Abilities (#408): ABILITY targeting needs `abilities` (an AbilityRuntimeBridge) and `payload.slot`;
## `payload.target_kind` is Command.ABILITY_TARGET_POINT (default) or ABILITY_TARGET_ENTITY, and
## `payload.owner` the caster (default: the first selected entity). The command is validated and queued like
## any order, and dispatch submits it to the bridge with the clicked point or entity; the bridge's own rules
## (range, target rule, cooldown) decide the activation at its next tick.

## Emitted when targeting starts (the order type) and when it ends, by a click, a cancel or a selection that
## became empty (&"").
signal targeting_changed(order_type: StringName)

const REASON_QUEUE_FULL := "queue_full"
## A formation MOVE whose layout yields no slot for the live, owned recipients (an invalid layout).
const REASON_NO_FORMATION_SLOTS := "no_formation_slots"
## An ABILITY command and no `abilities` bridge to submit it to.
const REASON_NO_ABILITY_RUNTIME := "no_ability_runtime"
## The order types `begin_targeting` accepts: the ones that take a clicked point or entity.
const TARGETED_TYPES: Array[StringName] = [Command.MOVE, Command.ATTACK_MOVE, Command.ABILITY]
## The simulation order kind of each command type a simulated unit takes in the order batch.
const SIM_KINDS := {
	Command.MOVE: SimulationFacade.ORDER_KIND_MOVE,
	Command.ATTACK_MOVE: SimulationFacade.ORDER_KIND_ATTACK_MOVE,
	Command.HOLD: SimulationFacade.ORDER_KIND_HOLD,
}

@export var team: int = 0:
	set(value):
		if value < 0:
			push_error("Team ID cannot be negative")
			return
		if value != team and queue != null:
			queue.clear()
			queue.team = value
		team = value
## Collision masks for picking (M0-10).
@export var picking_profile: PickingProfile = PickingProfile.new()
## Where the selection comes from (E-02).
@export var selection_events: EventChannel
## Where ORDER_ISSUED / ORDER_FAILED go (E-03); optional.
@export var order_events: EventChannel
## Playable area on the ground plane, (x, z) in 3D or (x, y) in 2D; empty means unbounded.
@export var map_bounds := Rect2():
	set(value):
		map_bounds = value
		validator.map_bounds = value
## Queue entries: one per command, or one per group order however many slot orders it holds.
@export_range(1, 1024) var queue_capacity := 64
## Layout for group MOVE orders (C-11); null sends every recipient to the picked point.
@export var formation: FormationLayout
## The simulation whose units this manager commands by ID; optional (M4-06).
@export var simulation: SimulationFacade
## InputMap action that, held while `command` is pressed, appends the MOVE as a waypoint (POLICY_APPEND)
## instead of replacing the recipients' orders. A missing action means every MOVE replaces.
@export var queue_action: StringName = &"queue_order"
## InputMap action that, held while `command` is pressed, makes the order an ATTACK_MOVE to the picked point
## (#340). A missing action means no attack-move from input.
@export var attack_move_action: StringName = &"attack_move"
## InputMap action that issues a HOLD for the selection (#340). A missing action means no hold from input.
@export var hold_action: StringName = &"hold_position"
## InputMap action that cancels targeting (#408), besides a right click. A missing action means only the
## right click and `cancel_targeting()` cancel.
@export var cancel_targeting_action: StringName = &"ui_cancel"
## Cursor per targeted order type while targeting (#408): order type -> Input.CursorShape (int) or a
## Texture2D. When targeting ends, a shape is set back to Input.CURSOR_ARROW and a texture replaced by
## `default_cursor`. Order types without an entry keep the cursor. A game that manages its own cursor
## can leave this empty and follow `targeting_changed` instead.
@export var targeting_cursors: Dictionary = {}
## Hotspot per order type for a Texture2D in `targeting_cursors`: order type -> Vector2 in texture
## pixels. An order type without an entry uses the texture's centre, which suits a crosshair.
@export var targeting_cursor_hotspots: Dictionary = {}
## The custom arrow cursor a targeting texture gives way to when targeting ends; null restores the
## system arrow. Set it when the game uses its own arrow (Godot cannot read back the previous one).
@export var default_cursor: Texture2D
## Hotspot of `default_cursor`, in texture pixels.
@export var default_cursor_hotspot := Vector2.ZERO

## The AbilityRuntimeBridge ABILITY commands are submitted to; optional (#408).
var abilities: RefCounted

var validator := CommandValidator.new()
var queue: CommandQueue
## Raycasts performed; input-driven only.
var pick_count := 0
## Batches sent to the simulation (one per dispatch that ordered simulated units).
var sim_batch_count := 0

var _selection: Array[int] = []
var _registry: EntityRegistry
## The order type being targeted, or &"" (#408), and its payload.
var _targeting_type: StringName = &""
var _targeting_payload := {}
## The cursor `targeting_cursors` applied for the current targeting, or null.
var _targeting_cursor: Variant = null


func _ready() -> void:
	if NodeWarnings.idle_in_editor(self):
		return
	queue = CommandQueue.new(team, queue_capacity)
	validator.map_bounds = map_bounds
	if selection_events != null:
		selection_events.subscribe(_on_selection_event)


## The scene tree warnings (#398): the selection channel the orders follow.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	NodeWarnings.add(warnings, NodeWarnings.missing_channel(selection_events, "selection_events", &"selection", "it never learns the selection, so a right click orders nobody"))
	NodeWarnings.add(warnings, NodeWarnings.channel_domain_problem(selection_events, "selection_events", &"selection"))
	NodeWarnings.add(warnings, NodeWarnings.channel_domain_problem(order_events, "order_events", &"orders"))
	return warnings


## Quick fix (#398): assign the selection channel another node of the scene uses.
func get_configuration_fixes() -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	NodeWarnings.add_fix(fixes, NodeWarnings.assign_channel_fix(self, &"selection_events", &"selection"))
	return fixes


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	cancel_targeting()
	if selection_events != null:
		selection_events.unsubscribe(_on_selection_event)


func _unhandled_input(event: InputEvent) -> void:
	if is_targeting() and _targeting_input(event):
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("command"):
		var screen_position: Vector2 = event.position if event is InputEventMouse else get_viewport().get_mouse_position()
		issue_at(screen_position, input_policy(), input_order_type())
	elif _has_action(hold_action) and event.is_action_pressed(hold_action) and not _selection.is_empty():
		# Not an exact match: Shift + H is the appended hold.
		issue_hold(input_policy())
		get_viewport().set_input_as_handled()


## While targeting: a `select` press issues the targeted order, a `command` press or `cancel_targeting_action`
## cancels. True when the event was used.
func _targeting_input(event: InputEvent) -> bool:
	if event.is_action_pressed("select"):
		issue_targeted(event.position if event is InputEventMouse else get_viewport().get_mouse_position(), input_policy())
		return true
	if event.is_action_pressed("command") or (_has_action(cancel_targeting_action) and event.is_action_pressed(cancel_targeting_action)):
		cancel_targeting()
		return true
	return false


## Starts targeting `order_type` (one of TARGETED_TYPES) for the current selection (#408): the next world
## click issues it with `payload` (see the class notes). A new call replaces the current targeting. Returns
## false, and changes nothing, for another type, an empty selection, or an ABILITY without `abilities` or
## an integer `payload.slot`.
func begin_targeting(order_type: StringName, payload: Dictionary = {}) -> bool:
	if not order_type in TARGETED_TYPES:
		push_error("CommandManager: %s is not a targeted order type" % order_type)
		return false
	if _selection.is_empty():
		return false
	if order_type == Command.ABILITY and (abilities == null or not payload.get("slot") is int):
		push_error("CommandManager: ability targeting needs `abilities` and an integer payload.slot")
		return false
	_restore_cursor()
	_targeting_type = order_type
	_targeting_payload = payload.duplicate(true)
	var cursor: Variant = targeting_cursors.get(order_type)
	if cursor is Texture2D:
		var hotspot: Variant = targeting_cursor_hotspots.get(order_type)
		if not hotspot is Vector2:
			hotspot = Vector2(cursor.get_size()) / 2.0
		_apply_custom_cursor(cursor, hotspot)
		_targeting_cursor = cursor
	elif cursor is int:
		Input.set_default_cursor_shape(cursor)
		_targeting_cursor = cursor
	targeting_changed.emit(order_type)
	return true


## Ends targeting without issuing anything; does nothing when not targeting.
func cancel_targeting() -> void:
	if is_targeting():
		_end_targeting()


func is_targeting() -> bool:
	return not _targeting_type.is_empty()


## The order type being targeted, or &"".
func get_targeting_type() -> StringName:
	return _targeting_type


## The cursor applied for the current targeting (an Input.CursorShape or a Texture2D), or null.
func get_targeting_cursor() -> Variant:
	return _targeting_cursor


## Ends targeting and issues the targeted order at `screen_position` with `policy`, as the targeting click
## does. Returns the commands that entered the queue; empty when not targeting.
func issue_targeted(screen_position: Vector2, policy: int = Command.POLICY_REPLACE) -> Array[Command]:
	if not is_targeting():
		return [] as Array[Command]
	pick_count += 1
	var picking := Picking.for_viewport(get_viewport())
	var hit: Dictionary = picking.pick(screen_position, picking_profile.command_mask)
	if hit.get("collider") == null:
		# Nothing pickable under the cursor: a point order goes to the ground point there.
		var ground: Variant = picking.screen_to_world(screen_position)
		if ground != null:
			hit = {"position": ground}
	return issue_targeted_hit(hit, policy)


## issue_targeted for a picking hit already made (`collider` and `position`, or only a ground `position`,
## e.g. a point picked on the minimap, #416): ends targeting and issues the targeted order with its payload.
## Returns the commands that entered the queue; empty when not targeting.
func issue_targeted_hit(hit: Dictionary, policy: int = Command.POLICY_REPLACE) -> Array[Command]:
	if not is_targeting():
		return [] as Array[Command]
	var order_type := _targeting_type
	var payload := _targeting_payload
	_end_targeting()
	return issue_hit(hit, policy, order_type, payload)


func _end_targeting() -> void:
	_restore_cursor()
	_targeting_type = &""
	_targeting_payload = {}
	targeting_changed.emit(&"")


func _restore_cursor() -> void:
	if _targeting_cursor is Texture2D:
		_apply_custom_cursor(default_cursor, default_cursor_hotspot if default_cursor != null else Vector2.ZERO)
	elif _targeting_cursor is int:
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)
	_targeting_cursor = null


## Sets the custom arrow cursor (null: the system arrow). The one place targeting changes a texture cursor.
func _apply_custom_cursor(texture: Texture2D, hotspot: Vector2) -> void:
	Input.set_custom_mouse_cursor(texture, Input.CURSOR_ARROW, hotspot)


## The policy the held modifiers ask for (MOVE, ATTACK_MOVE, HOLD): POLICY_APPEND while `queue_action` is
## pressed, otherwise POLICY_REPLACE.
func input_policy() -> int:
	if _has_action(queue_action) and Input.is_action_pressed(queue_action):
		return Command.POLICY_APPEND
	return Command.POLICY_REPLACE


## The order a `command` press asks for: Command.ATTACK_MOVE while `attack_move_action` is held, otherwise
## Command.MOVE (which build_command turns into ATTACK or FOLLOW on an entity).
func input_order_type() -> StringName:
	if _has_action(attack_move_action) and Input.is_action_pressed(attack_move_action):
		return Command.ATTACK_MOVE
	return Command.MOVE


func _process(_delta: float) -> void:
	if queue != null and not queue.is_empty():
		dispatch()


## The selection the next command will capture, in selection order.
func get_selection() -> Array[int]:
	return _selection.duplicate()


## Picks the target under `screen_position`, builds a command for the current selection, and
## enqueues it. `order_type` is Command.MOVE (a MOVE, ATTACK or FOLLOW by what is under the cursor),
## Command.ATTACK_MOVE (to the picked point whatever is there) or Command.ABILITY (see build_command). With a
## `formation`, a group MOVE or ATTACK_MOVE is split into one command per slot first, queued as one batch.
## `policy` (Command.POLICY_*) is the queue policy of a MOVE or ATTACK_MOVE, slot orders included; other
## types ignore it. `payload` is copied into each command's payload. Returns the commands that entered the
## queue (also those that will be rejected); empty when the queue was full or an ABILITY has no `abilities`
## bridge.
func issue_at(screen_position: Vector2, policy: int = Command.POLICY_REPLACE, order_type: StringName = Command.MOVE,
		payload: Dictionary = {}) -> Array[Command]:
	pick_count += 1
	var hit: Dictionary = Picking.for_viewport(get_viewport()).pick(screen_position, picking_profile.command_mask)
	return issue_hit(hit, policy, order_type, payload)


## issue_at for a picking hit already made (`collider` and `position`, or only a ground `position`).
func issue_hit(hit: Dictionary, policy: int = Command.POLICY_REPLACE, order_type: StringName = Command.MOVE,
		payload: Dictionary = {}) -> Array[Command]:
	var command := build_command(hit, order_type, payload)
	for key in payload:
		command.payload[key] = payload[key]
	if command.type == Command.ABILITY and abilities == null:
		_on_rejected(command, REASON_NO_ABILITY_RUNTIME)
		return [] as Array[Command]
	if command.type in Command.QUEUEABLE:
		command.policy = policy
	if formation != null and command.type in [Command.MOVE, Command.ATTACK_MOVE] and command.recipients.size() > 1:
		var facing: Variant = route_end_facing(command.recipients, command.target_position) if policy == Command.POLICY_APPEND else null
		var slot_commands := build_formation_commands(command.recipients, formation, command.target_position, facing, command.type)
		if not slot_commands.any(func(c: Command) -> bool: return c.payload.has("formation_slot")):
			# No slot at all: never fall back to sending the whole group to one point. Report why, as
			# the validator sees it (no live or owned unit, bad target) or as a layout failure.
			var reason := validator.validate(command, _view())
			_on_rejected(command, reason if not reason.is_empty() else REASON_NO_FORMATION_SLOTS)
			return [] as Array[Command]
		for slot_command in slot_commands:
			slot_command.issuer = command.issuer.duplicate()
			slot_command.policy = policy
			for key in payload:
				if not slot_command.payload.has(key):
					slot_command.payload[key] = payload[key]
		return slot_commands if enqueue_batch(slot_commands) else [] as Array[Command]
	return [command] as Array[Command] if enqueue(command) else [] as Array[Command]


## Queues a HOLD (#340) for the current selection with `policy` (POLICY_APPEND holds at the end of the
## routes). Returns the queued command, or empty when the queue was full.
func issue_hold(policy: int = Command.POLICY_REPLACE) -> Array[Command]:
	var command := Command.create(Command.HOLD, team, _selection)
	command.issuer = _issuer()
	command.policy = policy
	return [command] as Array[Command] if enqueue(command) else [] as Array[Command]


## A command for the current selection from a picking hit: MOVE on a surface, ATTACK on another
## team's entity, FOLLOW on an own entity. With `order_type` Command.ATTACK_MOVE it is an ATTACK_MOVE to
## the hit position, on a surface or an entity. A hit with a position and no collider (the ground point
## under the cursor) is a point: a MOVE or ATTACK_MOVE to it. With Command.ABILITY it is an ABILITY of
## `payload.owner` (default: the first selected entity) at the hit position and, for an
## ABILITY_TARGET_ENTITY `payload.target_kind`, the entity hit. Unknown targets leave the type empty, so
## validation fails.
func build_command(hit: Dictionary, order_type: StringName = Command.MOVE, payload: Dictionary = {}) -> Command:
	var command := Command.create(&"", team, _selection)
	command.issuer = _issuer()
	var collider: Node = hit.get("collider")
	if collider == null and hit.get("position") == null:
		return command
	if order_type == Command.ATTACK_MOVE:
		command.type = Command.ATTACK_MOVE
		command.target_position = hit.get("position")
		return command
	if order_type == Command.ABILITY:
		command.type = Command.ABILITY
		var owner: Variant = payload.get("owner", _selection[0] if not _selection.is_empty() else EntityId.INVALID)
		command.recipients.assign([owner] if owner is int and EntityId.is_valid(owner) else [])
		command.target_position = hit.get("position")
		if payload.get("target_kind", Command.ABILITY_TARGET_POINT) == Command.ABILITY_TARGET_ENTITY and collider != null:
			command.target_id = _entity_id_for(collider)
		return command
	if collider == null:
		command.type = Command.MOVE
		command.target_position = hit.get("position")
		return command
	var target_id := _entity_id_for(collider)
	if target_id != EntityId.INVALID:
		var target := _get_registry().resolve(target_id)
		command.target_id = target_id
		command.type = Command.ATTACK if "team" in target and target.team != team else Command.FOLLOW
	elif collider.is_in_group("surface"):
		command.type = Command.MOVE
		command.target_position = hit.get("position")
	return command


## One MOVE (or `order_type`, such as Command.ATTACK_MOVE) per assigned slot of `layout` around `anchor`
## (Vector2 or Vector3), each with exactly one recipient, in slot order. `payload.formation_slot` holds the slot index. `facing` is a direction;
## null faces from the group's centroid towards the anchor. Dead and stale IDs are skipped with a
## warning (FormationAssignment). Live units of another team take no part in the planning, so they
## cannot take a slot or turn the formation; each gets its own slot-less command to `anchor`, after the
## slot orders, which the validator refuses (recipient_not_owned). The commands are built, not
## queued; pass them to enqueue_batch.
func build_formation_commands(recipient_ids: Array[int], layout: FormationLayout, anchor: Variant,
		facing: Variant = null, order_type: StringName = Command.MOVE) -> Array[Command]:
	var commands: Array[Command] = []
	var world := _view()
	world.prefetch(recipient_ids)
	var owned: Array[int] = []
	var foreign: Array[int] = []
	var probe := Command.create(Command.MOVE, team, [] as Array[int])
	for id in recipient_ids:
		if validator.recipient_problem(probe, id, world) == CommandValidator.REASON_RECIPIENT_NOT_OWNED:
			if not id in foreign:
				foreign.append(id)
		else:
			owned.append(id)
	var assignment := FormationAssignment.plan(layout, owned, world, anchor, facing)
	for id: int in assignment.targets:
		var command := Command.create(order_type, team, [id] as Array[int], EntityId.INVALID, assignment.targets[id])
		command.payload = {"formation_slot": assignment.slots[id]}
		commands.append(command)
	for id in foreign:
		commands.append(Command.create(order_type, team, [id] as Array[int], EntityId.INVALID, anchor))
	return commands


## The facing of a group waypoint appended at `anchor`: from the centroid of where the recipients'
## routes end (the last queued target of a simulated unit, or its position when it has no orders)
## towards `anchor`. Null when no recipient is a simulated unit with a position, so the caller falls
## back to the current centroid.
func route_end_facing(recipient_ids: Array[int], anchor: Variant) -> Variant:
	if simulation == null:
		return null
	var ids := PackedInt64Array(recipient_ids)
	var positions := simulation.get_positions(ids)
	var sum := Vector2.ZERO
	var count := 0
	for i in ids.size():
		var orders := simulation.get_orders(ids[i])
		var end: Vector2 = orders.back()["target"] if not orders.is_empty() else positions[i]
		if end == Vector2.INF:
			continue
		sum += end
		count += 1
	if count == 0:
		return null
	var facing := _to_plane(anchor) - sum / count
	return null if facing.is_zero_approx() else facing


## Queues `command`. A full queue is reported as ORDER_FAILED (queue_full) and returns false.
func enqueue(command: Command) -> bool:
	if queue.enqueue(command):
		return true
	_on_rejected(command, REASON_QUEUE_FULL)
	return false


## Queues `commands` as one entry (CommandQueue.enqueue_batch): the per-slot orders of one group
## order take one place in the queue, whatever the group size. A full queue reports every command as
## ORDER_FAILED (queue_full), queues none of them, and returns false.
func enqueue_batch(commands: Array[Command]) -> bool:
	if queue.enqueue_batch(commands):
		return true
	for command in commands:
		_on_rejected(command, REASON_QUEUE_FULL)
	return false


## Validates and dispatches every queued command in order.
func dispatch() -> void:
	var world := _view()
	var sim_ids := PackedInt64Array()
	var sim_offsets := PackedInt32Array([0])
	var sim_targets := PackedVector2Array()
	var sim_policies := PackedInt32Array()
	var sim_kinds := PackedInt32Array()
	var stop_ids := PackedInt64Array()
	var stop_offsets := PackedInt32Array([0])
	# One boundary call for every recipient of the queue, not one per command.
	world.prefetch(queue.pending_recipients())
	for command in queue.drain_valid(validator, world, _on_rejected):
		_emit_issued(command)
		if command.type == Command.ABILITY:
			_submit_ability(command, world)
			continue
		var target: Variant = null
		if command.type in [Command.MOVE, Command.ATTACK_MOVE]:
			target = command.target_position
		elif command.type in [Command.ATTACK, Command.FOLLOW]:
			target = world.resolve(command.target_id)
		var context := {"command_sequence": command.sequence, "target_id": command.target_id, "policy": command.policy}
		var is_stop := command.type == Command.STOP
		# Orders reach the world in queue order: a switch between the orders (MOVE, ATTACK_MOVE, HOLD) and
		# STOP sends what was gathered.
		if is_stop and not sim_targets.is_empty():
			_submit_moves(sim_ids, sim_offsets, sim_targets, sim_policies, sim_kinds)
			sim_ids = PackedInt64Array()
			sim_offsets = PackedInt32Array([0])
			sim_targets = PackedVector2Array()
			sim_policies = PackedInt32Array()
			sim_kinds = PackedInt32Array()
		elif not is_stop and stop_offsets.size() > 1:
			_submit_stops(stop_ids, stop_offsets)
			stop_ids = PackedInt64Array()
			stop_offsets = PackedInt32Array([0])
		if command.payload.has("formation_slot"):
			context["formation_slot"] = command.payload["formation_slot"]
		if not command.payload.is_empty():
			context["payload"] = command.payload
		var row_start := stop_ids.size() if is_stop else sim_ids.size()
		for id in command.recipients:
			# Recorded IDs only; a recipient that died or changed team since validation is skipped.
			var problem := validator.recipient_problem(command, id, world)
			if problem == CommandValidator.REASON_RECIPIENT_MISSING and command.type in CommandValidator.SIMULATED_TYPES and world.has_simulation():
				# Stale since validation (or dropped by it): the world rejects and counts it alone.
				(stop_ids if is_stop else sim_ids).append(id)
				continue
			if not problem.is_empty():
				continue
			var recipient := world.resolve(id)
			if recipient == null:
				if command.type in CommandValidator.SIMULATED_TYPES and world.is_simulated(id):
					(stop_ids if is_stop else sim_ids).append(id)
			elif recipient.has_method("_on_command_issued"):
				recipient._on_command_issued(String(command.type), target, context)
		if (stop_ids.size() if is_stop else sim_ids.size()) > row_start:
			if is_stop:
				stop_offsets.append(stop_ids.size())
			else:
				sim_offsets.append(sim_ids.size())
				sim_targets.append(_to_plane(command.target_position) if command.target_position != null else Vector2.ZERO)
				sim_policies.append(command.policy)
				sim_kinds.append(SIM_KINDS[command.type])
	# One batch per run of orders or STOPs: one call, one row per command.
	if not sim_targets.is_empty():
		_submit_moves(sim_ids, sim_offsets, sim_targets, sim_policies, sim_kinds)
	if stop_offsets.size() > 1:
		_submit_stops(stop_ids, stop_offsets)


## Submits a validated ABILITY to `abilities` for each recipient still usable: the slot, the target kind,
## the target entity and the point on the simulation plane.
func _submit_ability(command: Command, world: EntityRegistryView) -> void:
	if abilities == null:
		_on_rejected(command, REASON_NO_ABILITY_RUNTIME)
		return
	var kind: int = command.payload.get("target_kind", Command.ABILITY_TARGET_POINT)
	var point := _to_plane(command.target_position) if command.target_position != null else Vector2.ZERO
	var target := command.target_id if kind == Command.ABILITY_TARGET_ENTITY else EntityId.INVALID
	for id in command.recipients:
		if validator.recipient_problem(command, id, world).is_empty():
			abilities.submit(id, command.payload["slot"], kind, target, point.x, point.y)


func _submit_moves(ids: PackedInt64Array, offsets: PackedInt32Array, targets: PackedVector2Array, policies: PackedInt32Array,
		kinds: PackedInt32Array) -> void:
	simulation.submit_move_orders(ids, offsets, targets, policies, kinds)
	sim_batch_count += 1


func _submit_stops(ids: PackedInt64Array, offsets: PackedInt32Array) -> void:
	simulation.submit_stop_orders(ids, offsets)
	sim_batch_count += 1


func _on_selection_event(event: GameEvent) -> void:
	if event.name != GameEvents.SELECTION_CHANGED:
		return
	_selection.assign(event.payload["selected"])
	if _selection.is_empty():
		cancel_targeting()
		if queue != null:
			queue.clear()


func _on_rejected(command: Command, reason: String) -> void:
	if order_events == null:
		return
	var subject := command.recipients[0] if not command.recipients.is_empty() else EntityId.INVALID
	order_events.emit(GameEvent.create(GameEvents.ORDER_FAILED, subject if EntityId.is_valid(subject) else EntityId.INVALID,
		command.target_id if EntityId.is_valid(command.target_id) else EntityId.INVALID, command.target_position,
		{"reason": reason, "command": command.type, "recipients": command.recipients.duplicate()}))


func _emit_issued(command: Command) -> void:
	if order_events == null:
		return
	order_events.emit(GameEvent.create(GameEvents.ORDER_ISSUED, command.recipients[0], command.target_id, command.target_position,
		{"command": command.type, "recipients": command.recipients.duplicate(), "sequence": command.sequence}))


func _issuer() -> Dictionary:
	return {"source": "player", "manager": String(get_path()) if is_inside_tree() else ""}


func _has_action(action: StringName) -> bool:
	return not action.is_empty() and InputMap.has_action(action)


func _entity_id_for(collider: Node) -> int:
	var registry := _get_registry()
	var node := collider
	while registry != null and node != null:
		var id := registry.id_of(node)
		if id != EntityId.INVALID:
			return id
		node = node.get_parent()
	return EntityId.INVALID


## A ground-plane point (Vector2 in 2D, Vector3 in 3D) on the simulation plane: (x, y) or (x, z).
func _to_plane(world_position: Variant) -> Vector2:
	return Vector2(world_position.x, world_position.z) if world_position is Vector3 else world_position


func _view() -> EntityRegistryView:
	return EntityRegistryView.new(_get_registry(), simulation)


func _get_registry() -> EntityRegistry:
	if _registry == null or not is_instance_valid(_registry):
		_registry = EntityRegistry.find_for(self)
	return _registry
