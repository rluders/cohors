extends UnitEntity
class_name Soldier

@export var material : StandardMaterial3D

func _ready() -> void:
	super()
	$MeshInstance3D.material_override = material

func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
	match command:
		# The soldier has no weapon: an attack-move (#340) walks like a move.
		"move", "attack_move":
			var data : MoveData = MoveData.new()
			data.target_position = target
			state_machine.transition_to("move", data)
		# STOP (M8-02) and HOLD (#340) are the idle transition: leaving the move state ends the movement.
		"idle", "stop", "hold":
			state_machine.transition_to("idle")
		_:
			push_warning("Unknown command: %s" % command)
