@tool
@icon("res://addons/cohors/icons/selectable.svg")
extends BaseComponent
class_name SelectableComponent
## Marks an entity as selectable by the SelectionManager. Set `root_entity`, and optionally a
## `selection_sprite` shown while the entity is selected. Emits `selected` and `deselected`.

signal selected
signal deselected

## The entity this component belongs to (BaseEntity in 3D, any entity node in 2D).
@export var root_entity : Node
## Shown while selected: a Sprite3D, Sprite2D, or any node with `visible` and `modulate`.
@export var selection_sprite: Node
@export var highlight_color: Color = Color(1, 1, 0, 1)

var is_selected : bool = false

func _ready() -> void:
	if Engine.is_editor_hint():
		update_configuration_warnings()
		return
	assert(root_entity != null, "root_entity must be set for SelectableComponent")
	
	if selection_sprite:
		selection_sprite.visible = false

## The scene tree warnings (#398). The SelectionManager finds this component under its entity's Components
## node (its owner does not matter), and `root_entity` must be set.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	NodeWarnings.add(warnings, NodeWarnings.component_entity_problem(self, false))
	if root_entity == null:
		warnings.append("root_entity is empty: set it to the entity this component belongs to.")
	return warnings


## Quick fix (#398): set `root_entity` to the entity whose Components node holds this component.
func get_configuration_fixes() -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	var entity := get_parent().get_parent() if get_parent() != null else null
	if root_entity == null and BaseComponent.is_entity(entity):
		fixes.append({"label": "Set root_entity to %s" % entity.name, "property": &"root_entity", "value": entity})
	return fixes


func select() -> void:
	if selection_sprite:
		selection_sprite.visible = true
		set_selection_color(highlight_color)
	
	is_selected = true
	
	selected.emit()

func deselect() -> void:
	if selection_sprite:
		selection_sprite.visible = false
	
	is_selected = false
	
	deselected.emit()

func toggle_selection() -> void:
	if is_selected:
		deselect()
	else:
		select()

func set_selection_color(color: Color) -> void:
	if selection_sprite and selection_sprite.modulate:
		selection_sprite.modulate = highlight_color
