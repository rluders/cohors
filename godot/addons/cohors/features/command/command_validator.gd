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

## Playable area on the ground plane: (x, z) in 3D, (x, y) in 2D. An empty rect means unbounded.
var map_bounds := Rect2()


func validate(command: Command, world: EntityRegistryView) -> String:
	if command == null:
		return REASON_NULL
	if not command.type in Command.TYPES:
		return REASON_UNKNOWN_TYPE
	if command.recipients.is_empty():
		return REASON_NO_RECIPIENTS
	for id in command.recipients:
		var problem := recipient_problem(command, id, world)
		if not problem.is_empty():
			return problem
	match command.type:
		Command.MOVE:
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
	return ""


## "" when `id` is a live entity owned by the command's team; checked again at dispatch.
func recipient_problem(command: Command, id: int, world: EntityRegistryView) -> String:
	var entity := world.resolve(id)
	if entity == null:
		return REASON_RECIPIENT_MISSING
	if not "team" in entity or entity.team != command.team:
		return REASON_RECIPIENT_NOT_OWNED
	return ""


func in_bounds(position: Variant) -> bool:
	if not map_bounds.has_area():
		return true
	var point: Vector2 = Vector2(position.x, position.z) if position is Vector3 else position
	return map_bounds.has_point(point)
