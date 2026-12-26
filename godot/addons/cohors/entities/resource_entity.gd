@tool
@icon("res://addons/cohors/icons/resource_entity.svg")
extends BaseEntity
class_name ResourceEntity
## A resource node entity (C-17, M6-04). The amount lives in a CollectableComponent under
## Components, created here when the scene has none; this class holds no resource arithmetic.

@export var resource_type: String = "default"
@export var resource_amount: int = 100
@export var is_collectable: bool = true



# BaseEntity registers on READY and ENTER_TREE; its _notification runs before this one, so the
# collectable rebinds to the entity's ID here (#396 review).
func _notification(what: int) -> void:
	if Engine.is_editor_hint():
		return
	if what == NOTIFICATION_READY or what == NOTIFICATION_ENTER_TREE:
		var collectable := get_collectable()
		if collectable != null:
			collectable.refresh_node_id()

func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	add_to_group("resources")
	if get_component(CollectableComponent) == null:
		var container := get_node_or_null(^"Components")
		if container == null:
			container = Node.new()
			container.name = "Components"
			add_child(container)
		var collectable := CollectableComponent.new()
		collectable.name = "Collectable"
		collectable.resource_type = resource_type
		collectable.resource_amount = resource_amount
		container.add_child(collectable)


func get_collectable() -> CollectableComponent:
	return get_component(CollectableComponent) as CollectableComponent


func get_remaining_resources() -> int:
	var collectable := get_collectable()
	return collectable.resource_amount if collectable != null else 0


func collect_resources(amount: int, collector: int = EntityId.INVALID) -> int:
	var collectable := get_collectable()
	if not is_collectable or collectable == null:
		return 0
	return collectable.collect(amount, collector)
