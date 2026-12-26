@tool
@icon("res://addons/cohors/icons/resource_entity.svg")
extends Node2D
class_name ResourceEntity2D
## A 2D resource node (#396): the 2D variant of ResourceEntity. The amount lives in a CollectableComponent
## under Components, created here when the scene has none. Like UnitEntity2D it registers with the world's
## EntityRegistry (C-01); 2D entities get a shared base when the entity layer is reworked.

@export var team: int = 0
@export var is_active: bool = true
## Vision radius in world units, read by the VisionManager.
@export var sight_range: int = 2
## Target extent (#380): see UnitEntity2D.target_radius.
@export_range(0, 100, 0.5, "or_greater") var target_radius: float = 0.0
## Target extent (#380): see BuildingEntity2D.target_size.
@export var target_size: Vector2 = Vector2.ZERO
@export var resource_type: String = "default"
@export var resource_amount: int = 100
@export var is_collectable: bool = true

var entity_id: int = EntityId.INVALID:
	set(_value):
		push_error("ResourceEntity2D.entity_id is assigned by the EntityRegistry")
	get:
		return _entity_id

var _entity_id: int = EntityId.INVALID
var _registry: EntityRegistry


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_READY:
			_register_identity()
		NOTIFICATION_ENTER_TREE:
			if is_node_ready():
				_register_identity()
		NOTIFICATION_EXIT_TREE:
			_unregister_identity()


## The scene tree warnings (#398): the team.
func _get_configuration_warnings() -> PackedStringArray:
	return NodeWarnings.entity_problems(self, true)


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	add_to_group("entities")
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


func has_entity_id() -> bool:
	return EntityId.is_valid(_entity_id)


## The first component under `Components` that is an instance of `type` (C-22), or null.
func get_component(type: Script) -> Node:
	return BaseComponent.find_on(self, type)


func has_component(type: Script) -> bool:
	return get_component(type) != null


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


func _register_identity() -> void:
	if Engine.is_editor_hint() or has_entity_id():
		return
	_registry = EntityRegistry.find_for(self)
	if _registry != null:
		_entity_id = _registry.register(self)
		var collectable := get_collectable()
		if collectable != null:
			collectable.refresh_node_id()


func _unregister_identity() -> void:
	if _registry != null and has_entity_id():
		_registry.unregister(_entity_id)
	_entity_id = EntityId.INVALID
	_registry = null
