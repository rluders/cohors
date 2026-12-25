# meta-name: Cohors building
# meta-description: A building that produces units and takes rally orders.
# meta-default: true
extends BuildingEntity
## A building. Add a ProductionComponent child to queue units with start_production(); a command for
## the selected building sets the rally point of what it produces.


func _ready() -> void:
	super()


## CommandManager recipient (C-06). The base sets the production rally point (MOVE, FOLLOW, ATTACK)
## or clears it (STOP).
func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
	super(command, target, context)
