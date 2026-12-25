# meta-name: Cohors unit order handler
# meta-description: A 3D unit with one handler per order type (move, attack-move, attack, follow, hold, stop).
# meta-default: false
extends UnitEntity
## Handles every order CommandManager sends a Node unit. `context["policy"]` is the queue policy of a
## MOVE, ATTACK_MOVE or HOLD (Command.POLICY_REPLACE, POLICY_APPEND, POLICY_INTERRUPT).


## CommandManager recipient (C-06).
func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
	match StringName(command):
		Command.MOVE:
			_on_move(target, context)
		Command.ATTACK_MOVE:
			_on_attack_move(target, context)
		Command.ATTACK:
			_on_attack(target as Node, context)
		Command.FOLLOW:
			_on_follow(target as Node, context)
		Command.HOLD:
			_on_hold(context)
		Command.STOP:
			stop()


func _on_move(point: Vector3, _context: Dictionary) -> void:
	move(point)


func _on_attack_move(point: Vector3, _context: Dictionary) -> void:
	# Move, and let an AttackComponent acquire targets on the way.
	move(point)


func _on_attack(target: Node, _context: Dictionary) -> void:
	if target is Node3D:
		move((target as Node3D).global_position)


func _on_follow(target: Node, _context: Dictionary) -> void:
	if target is Node3D:
		move((target as Node3D).global_position)


func _on_hold(_context: Dictionary) -> void:
	stop()
