class_name Command
extends Resource
## Command (C-06, M1-09): one order from a team to a fixed set of recipient entities. Shaped so a C#
## executor (M4-06) can consume the same fields. A selection-wide order captures every selected ID
## when it is built, so later selection changes do not alter it.

const MOVE := &"move"
const ATTACK := &"attack"
const FOLLOW := &"follow"
const TYPES: Array[StringName] = [MOVE, ATTACK, FOLLOW]

@export var type: StringName
## The issuing team.
@export var team: int = 0
## Recipient EntityIds in selection order; an order with none is invalid.
@export var recipients: Array[int] = []
## The target entity (ATTACK, FOLLOW), or EntityId.INVALID.
@export var target_id: int = EntityId.INVALID
## The target world position (MOVE): Vector3 in 3D, Vector2 in 2D; null when unused.
@export var target_position: Variant = null
## Command-specific data.
@export var payload: Dictionary = {}
## Who issued it, e.g. {"source": "player", "manager": path}.
@export var issuer: Dictionary = {}
## Set by the queue: the enqueue order within the team.
@export var sequence: int = -1


static func create(command_type: StringName, issuing_team: int, recipient_ids: Array[int], target_entity: int = EntityId.INVALID,
		position: Variant = null) -> Command:
	var command := Command.new()
	command.type = command_type
	command.team = issuing_team
	command.recipients = recipient_ids.duplicate()
	command.target_id = target_entity
	command.target_position = position
	return command
