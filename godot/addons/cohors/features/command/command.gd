class_name Command
extends Resource
## Command (C-06, M1-09): one order from a team to a fixed set of recipient entities. Shaped so a C#
## executor (M4-06) can consume the same fields. A selection-wide order captures every selected ID
## when it is built, so later selection changes do not alter it.

const MOVE := &"move"
const ATTACK := &"attack"
const FOLLOW := &"follow"
## Cancels the recipients' active and pending orders (M8-02); needs no target.
const STOP := &"stop"
## Moves to a position like MOVE, engaging enemies met on the way, then goes on (#340); takes a policy.
const ATTACK_MOVE := &"attack_move"
## Hold position (#340): stop, and hold (fire in range, never move) until the next order; needs no target
## and takes a policy, so a queued hold closes a route.
const HOLD := &"hold"
const TYPES: Array[StringName] = [MOVE, ATTACK, FOLLOW, STOP, ATTACK_MOVE, HOLD]
## The types that carry a `policy`: they become orders in the recipients' queues.
const QUEUEABLE: Array[StringName] = [MOVE, ATTACK_MOVE, HOLD]
## How a MOVE, ATTACK_MOVE or HOLD meets the orders its recipients already hold (M8-02): the values of
## SimulationFacade.OrderPolicy. REPLACE is the immediate order every MOVE was before queues.
const POLICY_REPLACE := 0
const POLICY_APPEND := 1
const POLICY_INTERRUPT := 2

@export var type: StringName
## The issuing team.
@export var team: int = 0
## Recipient EntityIds in selection order; an order with none is invalid.
@export var recipients: Array[int] = []
## The target entity (ATTACK, FOLLOW), or EntityId.INVALID.
@export var target_id: int = EntityId.INVALID
## The target world position (MOVE, ATTACK_MOVE): Vector3 in 3D, Vector2 in 2D; null when unused.
@export var target_position: Variant = null
## The queue policy of a MOVE, ATTACK_MOVE or HOLD: POLICY_REPLACE (default), POLICY_APPEND or POLICY_INTERRUPT.
@export var policy: int = POLICY_REPLACE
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
