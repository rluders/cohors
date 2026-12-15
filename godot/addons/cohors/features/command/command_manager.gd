extends BaseManager
class_name CommandManager
## Builds commands from player input, queues them per team, validates them, and dispatches each to
## its recorded recipient IDs (C-06, M1-09). The target is picked once, when the command action is
## pressed; there is no hover raycast. The current selection comes from SELECTION_CHANGED on
## `selection_events`, so the manager needs no reference to the SelectionManager. Accepted commands
## emit ORDER_ISSUED and rejected ones ORDER_FAILED with a reason (E-03) on `order_events`.
##
## Recipients must implement `_on_command_issued(command: String, target: Variant, context:
## Dictionary)`; target is the position for MOVE and the target entity for ATTACK and FOLLOW.

const REASON_QUEUE_FULL := "queue_full"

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
@export_range(1, 1024) var queue_capacity := 64

var validator := CommandValidator.new()
var queue: CommandQueue
## Raycasts performed; input-driven only.
var pick_count := 0

var _selection: Array[int] = []
var _registry: EntityRegistry


func _ready() -> void:
	queue = CommandQueue.new(team, queue_capacity)
	validator.map_bounds = map_bounds
	if selection_events != null:
		selection_events.subscribe(_on_selection_event)


func _exit_tree() -> void:
	if selection_events != null:
		selection_events.unsubscribe(_on_selection_event)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("command"):
		var screen_position: Vector2 = event.position if event is InputEventMouse else get_viewport().get_mouse_position()
		issue_at(screen_position)


func _process(_delta: float) -> void:
	if queue != null and not queue.is_empty():
		dispatch()


## The selection the next command will capture, in selection order.
func get_selection() -> Array[int]:
	return _selection.duplicate()


## Picks the target under `screen_position`, builds a command for the current selection, and
## enqueues it. Returns the command (also when it will be rejected) or null when the queue is full.
func issue_at(screen_position: Vector2) -> Command:
	pick_count += 1
	var hit: Dictionary = Picking.for_viewport(get_viewport()).pick(screen_position, picking_profile.command_mask)
	var command := build_command(hit)
	return command if enqueue(command) else null


## A command for the current selection from a picking hit: MOVE on a surface, ATTACK on another
## team's entity, FOLLOW on an own entity. Unknown targets leave the type empty, so validation fails.
func build_command(hit: Dictionary) -> Command:
	var command := Command.create(&"", team, _selection)
	command.issuer = {"source": "player", "manager": String(get_path()) if is_inside_tree() else ""}
	var collider: Node = hit.get("collider")
	if collider == null:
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


## Queues `command`. A full queue is reported as ORDER_FAILED (queue_full) and returns false.
func enqueue(command: Command) -> bool:
	if queue.enqueue(command):
		return true
	_on_rejected(command, REASON_QUEUE_FULL)
	return false


## Validates and dispatches every queued command in order.
func dispatch() -> void:
	var world := _view()
	for command in queue.drain_valid(validator, world, _on_rejected):
		_emit_issued(command)
		var target: Variant = command.target_position if command.type == Command.MOVE else world.resolve(command.target_id)
		var context := {"command_sequence": command.sequence, "target_id": command.target_id}
		for id in command.recipients:
			# Recorded IDs only; a recipient that died or changed team since validation is skipped.
			if not validator.recipient_problem(command, id, world).is_empty():
				continue
			var recipient := world.resolve(id)
			if recipient.has_method("_on_command_issued"):
				recipient._on_command_issued(String(command.type), target, context)


func _on_selection_event(event: GameEvent) -> void:
	if event.name != GameEvents.SELECTION_CHANGED:
		return
	_selection.assign(event.payload["selected"])
	if _selection.is_empty() and queue != null:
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


func _entity_id_for(collider: Node) -> int:
	var registry := _get_registry()
	var node := collider
	while registry != null and node != null:
		var id := registry.id_of(node)
		if id != EntityId.INVALID:
			return id
		node = node.get_parent()
	return EntityId.INVALID


func _view() -> EntityRegistryView:
	return EntityRegistryView.new(_get_registry())


func _get_registry() -> EntityRegistry:
	if _registry == null or not is_instance_valid(_registry):
		_registry = EntityRegistry.find_for(self)
	return _registry
