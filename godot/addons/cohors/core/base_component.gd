@tool
@icon("res://addons/cohors/icons/component.svg")
extends Node
class_name BaseComponent
## Base class for entity components, placed under an entity's `Components` child. `find_on(entity, Type)`
## finds the first component of a script type under an entity, in scene order, for 2D and 3D entities.

func _ready() -> void:
	update_configuration_warnings()

## The scene tree warnings (#398). Every component needs an entity: its owner (the root of the scene it
## is saved in, which the components read) must be an entity, and it must sit under that entity's
## Components node. Subclasses append their own rules to super(), and offer quick fixes in
## get_configuration_fixes() (see NodeWarnings).
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	NodeWarnings.add(warnings, NodeWarnings.component_entity_problem(self))
	return warnings


## The quick fixes for this component's warnings (#398), applied by the editor with undo. None here.
func get_configuration_fixes() -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	return fixes


## The first child of `entity`'s Components node that is an instance of `type` (or a subclass), in
## scene order, or null (C-22). Works for any entity node, 2D or 3D; BaseEntity.get_component uses it.
static func find_on(entity: Node, type: Script) -> Node:
	if entity == null or type == null:
		return null
	var container := entity.get_node_or_null(^"Components")
	if container == null:
		return null
	for child in container.get_children():
		if is_instance_of(child, type):
			return child
	return null


## True when `node` meets the minimal entity contract any host (2D or 3D, BaseEntity or not) must satisfy
## for the feature components: an `entity_id: int` property and a `team: int` property. A `Components`
## child node is also needed for find_on() lookups (see docs/components.md "Minimal entity contract").
static func is_entity(node: Node) -> bool:
	return node != null and "entity_id" in node and "team" in node


## `node`'s EntityId, or EntityId.INVALID when it has no `entity_id` property.
static func entity_id_of(node: Node) -> int:
	return node.entity_id if node != null and "entity_id" in node else EntityId.INVALID
