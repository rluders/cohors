extends Node2D
## One simple 2D unit for the sandbox (M0-09). Its position and facing are set only through the
## spatial adapter (C-03), the same calling code a 3D unit uses. Demo only.

@export var start_position := Vector2.ZERO
@export var start_facing := Vector2.RIGHT
@export var radius := 24.0
@export var color := Color(0.85, 0.3, 0.25)

var spatial: SpatialAdapter2D
## The unit's EntityId (C-01) from the sandbox's EntityRegistry; EntityId.INVALID outside a world.
var entity_id: int = EntityId.INVALID
var _registry: EntityRegistry


func _ready() -> void:
	spatial = SpatialAdapter2D.new(self)
	spatial.apply_transform(start_position, start_facing)
	_registry = EntityRegistry.find_for(self)
	if _registry != null:
		entity_id = _registry.register(self)


func _notification(what: int) -> void:
	if what == NOTIFICATION_EXIT_TREE and _registry != null:
		_registry.unregister(entity_id)
		entity_id = EntityId.INVALID
		_registry = null


func _draw() -> void:
	draw_circle(Vector2.ZERO, radius, color)
	draw_line(Vector2.ZERO, Vector2(radius * 1.5, 0.0), Color.WHITE, 3.0)
