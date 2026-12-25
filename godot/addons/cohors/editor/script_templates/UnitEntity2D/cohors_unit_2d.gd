# meta-name: Cohors unit (2D)
# meta-description: A 2D unit that moves where it is ordered and stops on STOP or HOLD.
# meta-default: true
extends UnitEntity2D
## A 2D unit. Add a SelectableComponent child so the SelectionManager can pick it, and set
## `movement_profile` for its speed. For 3D, use the UnitEntity template.


func _ready() -> void:
	super()


## CommandManager recipient (C-06): `target` is the picked point for MOVE and ATTACK_MOVE, the entity
## for ATTACK and FOLLOW, and null for STOP and HOLD.
func _on_command_issued(command: String, target: Variant, _context: Dictionary) -> void:
	match StringName(command):
		Command.MOVE, Command.ATTACK_MOVE:
			move(target)
		Command.STOP, Command.HOLD:
			stop()
