@tool
@icon("res://addons/cohors/icons/building.svg")
extends Node2D
class_name BuildingEntity2D
## A 2D building (#396): the 2D variant of BuildingEntity, with the same exports, production and command
## handling. Like UnitEntity2D it registers with the world's EntityRegistry (C-01) and finds components under
## `Components`; 2D entities get a shared base when the entity layer is reworked.

@export var team: int = 0
@export var is_active: bool = true
## Vision radius in world units, read by the VisionManager.
@export var sight_range: int = 2
## Target extent (#380): see UnitEntity2D.target_radius.
@export_range(0, 100, 0.5, "or_greater") var target_radius: float = 0.0
## Target extent (#380): the footprint rectangle centred on the building, full width and height in world
## units. Vector2.ZERO is no rectangle.
@export var target_size: Vector2 = Vector2.ZERO
@export var building_type: String = "default"
@export var production_time: float = 5.0

var entity_id: int = EntityId.INVALID:
	set(_value):
		push_error("BuildingEntity2D.entity_id is assigned by the EntityRegistry")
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
	add_to_group("buildings")


func has_entity_id() -> bool:
	return EntityId.is_valid(_entity_id)


## The first component under `Components` that is an instance of `type` (C-22), or null.
func get_component(type: Script) -> Node:
	return BaseComponent.find_on(self, type)


func has_component(type: Script) -> bool:
	return get_component(type) != null


## The target layer (#338) of a building: TargetLayers.STRUCTURE. Override it for a game layer.
func get_target_layer() -> int:
	return TargetLayers.STRUCTURE


## See BuildingEntity.start_production.
func start_production(scene: PackedScene, duration: float = -1.0) -> bool:
	var production := get_component(ProductionComponent) as ProductionComponent
	if production == null:
		push_warning("BuildingEntity2D: no ProductionComponent.")
		return false
	return production.request(scene, duration if duration >= 0.0 else production_time)


## See BuildingEntity._on_command_issued: commands set the ProductionComponent's rally point.
func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
	var production := get_component(ProductionComponent) as ProductionComponent
	if production != null:
		production.apply_command(command, target, context)


func _register_identity() -> void:
	if Engine.is_editor_hint() or has_entity_id():
		return
	_registry = EntityRegistry.find_for(self)
	if _registry != null:
		_entity_id = _registry.register(self)


func _unregister_identity() -> void:
	if _registry != null and has_entity_id():
		_registry.unregister(_entity_id)
	_entity_id = EntityId.INVALID
	_registry = null
