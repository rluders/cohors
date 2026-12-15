extends Node2D
## One simple 2D unit for the sandbox (M0-09). Its position and facing are set only through the
## spatial adapter (C-03), the same calling code a 3D unit uses. It registers with the EntityRegistry
## and is selectable through the shared SelectionManager (M1-10): a team, a pick body on layer 2, and
## a SelectableComponent under Components. Demo only.

@export var start_position := Vector2.ZERO
@export var start_facing := Vector2.RIGHT
@export var radius := 24.0
@export var color := Color(0.85, 0.3, 0.25)
@export var team := 0
@export var selected_color := Color(1, 1, 0)

var is_selected := false

var spatial: SpatialAdapter2D
## The unit's EntityId (C-01) from the sandbox's EntityRegistry; EntityId.INVALID outside a world.
var entity_id: int = EntityId.INVALID
var _registry: EntityRegistry


func _ready() -> void:
	spatial = SpatialAdapter2D.new(self)
	spatial.apply_transform(start_position, start_facing)
	var selectable := BaseComponent.find_on(self, SelectableComponent) as SelectableComponent
	if selectable != null:
		selectable.selected.connect(_set_selected.bind(true))
		selectable.deselected.connect(_set_selected.bind(false))
	_registry = EntityRegistry.find_for(self)
	if _registry != null:
		entity_id = _registry.register(self)


func _notification(what: int) -> void:
	if what == NOTIFICATION_EXIT_TREE and _registry != null:
		_registry.unregister(entity_id)
		entity_id = EntityId.INVALID
		_registry = null


func _set_selected(value: bool) -> void:
	is_selected = value
	queue_redraw()


func _draw() -> void:
	draw_circle(Vector2.ZERO, radius, color)
	if is_selected:
		draw_arc(Vector2.ZERO, radius + 6.0, 0.0, TAU, 48, selected_color, 3.0)
	draw_line(Vector2.ZERO, Vector2(radius * 1.5, 0.0), Color.WHITE, 3.0)
