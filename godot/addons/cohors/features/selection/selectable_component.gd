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
	assert(root_entity != null, "root_entity must be set for SelectableComponent")
	
	if selection_sprite:
		selection_sprite.visible = false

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
