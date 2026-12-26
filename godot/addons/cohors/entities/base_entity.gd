@tool
@icon("res://addons/cohors/icons/entity.svg")
extends Node3D
class_name BaseEntity
## The 3D entity base class: `team`, `is_active`, `sight_range`, the `entity_id` the EntityRegistry
## assigns, and typed component lookup under `Components`. Subclass it, or use UnitEntity, BuildingEntity
## or ResourceEntity. A tool script for its configuration warnings (#398): nothing else runs in the editor.

@export var team: int = 0
@export var is_active: bool = true

@export var sight_range : int = 2
## Target extent (#380, TargetExtents): attacks measure range to the nearest point of this shape on the (x, z)
## plane instead of the entity's position. A radius for units, in metres; 0 is a point.
@export_range(0, 10, 0.05, "or_greater") var target_radius: float = 0.0
## Target extent (#380): a footprint rectangle centred on the entity, aligned with the x and z axes, full width
## and depth in metres, for buildings. Vector2.ZERO is no rectangle.
@export var target_size: Vector2 = Vector2.ZERO

var components : Array[Node] = []

## This entity's EntityId (C-01) while it is in a world with an EntityRegistry; EntityId.INVALID
## before it is ready, after it leaves the tree, or when the world has no registry.
var entity_id: int = EntityId.INVALID:
	set(_value):
		push_error("BaseEntity.entity_id is assigned by the EntityRegistry")
	get:
		return _entity_id

var _entity_id: int = EntityId.INVALID
## The registry resolved once per tree entry and cached.
var _registry: EntityRegistry


## True while the entity holds a live ID.
func has_entity_id() -> bool:
	return EntityId.is_valid(_entity_id)


# Registration runs from notifications, which reach every script in the inheritance chain, so a
# subclass that overrides _ready without calling super() still registers. READY covers the first
# entry; ENTER_TREE covers re-entry after a reparent; EXIT_TREE always unregisters.
func _notification(what: int) -> void:
	match what:
		NOTIFICATION_READY:
			_register_identity()
		NOTIFICATION_ENTER_TREE:
			if is_node_ready():
				_register_identity()
		NOTIFICATION_EXIT_TREE:
			_unregister_identity()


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

func _ready() -> void:
	if Engine.is_editor_hint():
		return
	add_to_group("entities")
	if has_node("Components"):
		# Initialize components array with existing components
		for child in $Components.get_children():
			components.append(child)
		$Components.connect("child_entered_tree", _on_new_component_added)
		$Components.connect("child_exiting_tree", _on_new_component_removed)

## The scene tree warnings (#398): the team. UnitEntity adds its profiles.
func _get_configuration_warnings() -> PackedStringArray:
	return NodeWarnings.entity_problems(self, true)


## The first component under `Components` that is an instance of `type`, in scene order, or null.
## `type` is a component class (e.g. SelectableComponent) and also matches its subclasses, so
## MeleeAttackComponent satisfies AttackComponent. Node names are never used (C-22).
func get_component(type: Script) -> Node:
	return BaseComponent.find_on(self, type)

## True exactly when get_component(type) finds a component.
func has_component(type: Script) -> bool:
	return get_component(type) != null

func is_revealing() -> bool:
	return true;

func _on_new_component_added(component : Node) -> void:
	components.append(component)

func _on_new_component_removed(component : Node) -> void:
	components.erase(component)
