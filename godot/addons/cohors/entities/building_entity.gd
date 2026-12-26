@tool
@icon("res://addons/cohors/icons/building.svg")
extends BaseEntity
class_name BuildingEntity
## A 3D building entity. It hosts a ProductionComponent and queues scenes on it; as a CommandManager
## recipient, a command for the selected building sets or clears its rally point.

@export var building_type: String = "default"
@export var production_time: float = 5.0

func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	add_to_group("buildings")


## The target layer (#338) of a building: TargetLayers.STRUCTURE. Override it for a game layer.
func get_target_layer() -> int:
	return TargetLayers.STRUCTURE


## Queues `scene` on this building's ProductionComponent. Returns false when the building has none,
## or the queue is full. `duration` < 0 uses the component's default_production_time.
func start_production(scene: PackedScene, duration: float = -1.0) -> bool:
	var production := get_component(ProductionComponent) as ProductionComponent
	if production == null:
		push_warning("BuildingEntity: no ProductionComponent.")
		return false
	return production.request(scene, duration if duration >= 0.0 else production_time)

## CommandManager recipient (C-06): a command for a selected building sets its production rally point
## (#344): MOVE rallies to the point, FOLLOW / ATTACK to the entity, STOP clears it. A building without a
## ProductionComponent ignores commands.
func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
	var production := get_component(ProductionComponent) as ProductionComponent
	if production != null:
		production.apply_command(command, target, context)
