@tool
extends Node
class_name BaseComponent

func _ready() -> void:
	update_configuration_warnings()

func _get_configuration_warnings() -> PackedStringArray:
	var warnings : PackedStringArray = PackedStringArray([])
	if owner == null or not "team" in owner:
		warnings.append("Component's owner is not an entity (BaseEntity or a node with a team)")
	return warnings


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
