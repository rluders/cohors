extends BaseEntity
class_name BuildingEntity

@export var building_type: String = "default"
@export var production_time: float = 5.0

func _ready() -> void:
	super()
	add_to_group("buildings")

# Adds an item to the building's queue; QueueComponent does not run production.
func start_production(scene: PackedScene) -> void:
	var queue = get_component(QueueComponent) as QueueComponent
	if queue:
		queue.add_to_queue(scene)
