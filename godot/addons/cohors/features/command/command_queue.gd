class_name CommandQueue
extends RefCounted
## A per-team, ordered command queue (C-06, M1-09). Commands leave in enqueue order. A full queue
## refuses new commands (enqueue returns false) so the caller can report it; nothing is dropped
## silently.

var team: int
var capacity: int

var _commands: Array[Command] = []
var _next_sequence := 0


func _init(queue_team: int = 0, queue_capacity: int = 64) -> void:
	team = queue_team
	capacity = queue_capacity


## Appends `command` and stamps its sequence. Returns false when the queue is full.
func enqueue(command: Command) -> bool:
	if _commands.size() >= capacity:
		return false
	command.sequence = _next_sequence
	_next_sequence += 1
	_commands.append(command)
	return true


func peek() -> Command:
	return _commands[0] if not _commands.is_empty() else null


func size() -> int:
	return _commands.size()


func is_empty() -> bool:
	return _commands.is_empty()


func clear() -> void:
	_commands.clear()


## Removes every queued command in order and returns those the validator accepts. Each rejected
## command is passed to `on_rejected(command, reason)` when given.
func drain_valid(validator: CommandValidator, world: EntityRegistryView, on_rejected := Callable()) -> Array[Command]:
	var accepted: Array[Command] = []
	var pending := _commands
	_commands = []
	for command in pending:
		var reason := validator.validate(command, world)
		if reason.is_empty():
			accepted.append(command)
		elif on_rejected.is_valid():
			on_rejected.call(command, reason)
	return accepted
