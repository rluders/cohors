class_name CommandValidator
extends RefCounted
## The command validator seam (C-06, M1-09). validate() returns "" or one of the REASON_* codes. It
## only reads the world through an EntityRegistryView and never mutates anything. Subclass it for
## game rules and call super.validate() first to keep the built-in checks.

const REASON_NULL := "null_command"
const REASON_UNKNOWN_TYPE := "unknown_type"
const REASON_NO_RECIPIENTS := "no_recipients"
const REASON_RECIPIENT_MISSING := "recipient_missing"
const REASON_RECIPIENT_NOT_OWNED := "recipient_not_owned"
const REASON_TARGET_MISSING := "target_missing"
const REASON_TARGET_KIND := "invalid_target_kind"
const REASON_OUT_OF_BOUNDS := "out_of_bounds"
## A simulated unit received an order the simulation cannot execute yet (MOVE, ATTACK_MOVE, HOLD and STOP run;
## ATTACK and FOLLOW wait for M6).
const REASON_UNSUPPORTED_FOR_SIMULATED := "unsupported_for_simulated"
const REASON_INVALID_POLICY := "invalid_policy"
## An ABILITY command without an integer `payload.slot` (#408).
const REASON_INVALID_ABILITY := "invalid_ability"
## The recipient is down (DownedComponent, #455): it takes no orders and casts no abilities. Like a missing
## recipient of a simulation, it is dropped on its own; the order is refused only when no recipient is left.
const REASON_RECIPIENT_DOWNED := "recipient_downed"
## The command types a simulated unit carries out (SimulationFacade orders).
const SIMULATED_TYPES: Array[StringName] = [Command.MOVE, Command.STOP, Command.ATTACK_MOVE, Command.HOLD]

## Playable area on the ground plane: (x, z) in 3D, (x, y) in 2D. An empty rect means unbounded.
var map_bounds := Rect2()


func validate(command: Command, world: EntityRegistryView) -> String:
	if command == null:
		return REASON_NULL
	if not command.type in Command.TYPES:
		return REASON_UNKNOWN_TYPE
	if command.recipients.is_empty():
		return REASON_NO_RECIPIENTS
	if command.policy < Command.POLICY_REPLACE or command.policy > Command.POLICY_INTERRUPT:
		return REASON_INVALID_POLICY
	world.prefetch(command.recipients)
	var first_problem := ""
	var usable := 0
	for id in command.recipients:
		var problem := recipient_problem(command, id, world)
		if problem.is_empty():
			usable += 1
		elif (problem == REASON_RECIPIENT_MISSING and world.has_simulation()) or problem == REASON_RECIPIENT_DOWNED:
			# With a simulation, a stale recipient is dropped on its own (the world counts it); the other
			# recipients of a selection-wide order still get the order. A downed recipient is dropped the same way.
			if first_problem.is_empty():
				first_problem = problem
		else:
			return problem
	if usable == 0:
		return first_problem
	match command.type:
		Command.MOVE, Command.ATTACK_MOVE:
			if command.target_id != EntityId.INVALID or not (command.target_position is Vector2 or command.target_position is Vector3):
				return REASON_TARGET_KIND
			if not in_bounds(command.target_position):
				return REASON_OUT_OF_BOUNDS
		Command.ATTACK, Command.FOLLOW:
			var target := world.resolve(command.target_id)
			if target == null:
				return REASON_TARGET_MISSING
			var hostile: bool = "team" in target and target.team != command.team
			if hostile != (command.type == Command.ATTACK):
				return REASON_TARGET_KIND
		Command.ABILITY:
			if not command.payload.get("slot") is int:
				return REASON_INVALID_ABILITY
			match command.payload.get("target_kind", Command.ABILITY_TARGET_POINT):
				Command.ABILITY_TARGET_ENTITY:
					if world.resolve(command.target_id) == null and not world.is_simulated(command.target_id):
						return REASON_TARGET_MISSING
				Command.ABILITY_TARGET_POINT:
					if not (command.target_position is Vector2 or command.target_position is Vector3):
						return REASON_TARGET_KIND
					if not in_bounds(command.target_position):
						return REASON_OUT_OF_BOUNDS
				_:
					return REASON_TARGET_KIND
	return ""


## "" when `id` is a live entity owned by the command's team and not down; checked again at dispatch.
func recipient_problem(command: Command, id: int, world: EntityRegistryView) -> String:
	var entity := world.resolve(id)
	if entity == null and world.is_simulated(id):
		# A simulated unit belongs to the issuing manager's team (it has no Node, so no `team` property). Its
		# abilities live in the AbilityRuntime, keyed by the same ID, so it can also cast.
		return "" if command.type in SIMULATED_TYPES or command.type == Command.ABILITY else REASON_UNSUPPORTED_FOR_SIMULATED
	if entity == null:
		return REASON_RECIPIENT_MISSING
	if not "team" in entity or entity.team != command.team:
		return REASON_RECIPIENT_NOT_OWNED
	if DownedComponent.is_entity_downed(entity):
		return REASON_RECIPIENT_DOWNED
	return ""


func in_bounds(position: Variant) -> bool:
	if not map_bounds.has_area():
		return true
	var point: Vector2 = Vector2(position.x, position.z) if position is Vector3 else position
	return map_bounds.has_point(point)
