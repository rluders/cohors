@tool
@icon("res://addons/cohors/icons/unit.svg")
extends Node2D
class_name UnitEntity2D
## A 2D unit (M3-02): the 2D variant of UnitEntity. Movement (C-09) goes through the same UnitMover,
## on the (x, y) plane of a SpatialAdapter2D (C-03), stepped by the world's MovementSystem with paths
## from a 2D navigation backend (C-07). Same signals, orders, and failure reasons as UnitEntity. It
## registers with the world's EntityRegistry (C-01) and finds components under `Components` like
## BaseEntity; 2D entities get a shared base when the entity layer is reworked (M4).

## Emitted once per completed move order: when the unit is within arrival_tolerance of the goal, or
## when it is stuck anywhere inside arrival_radius of the goal (other units crowd it; up to 2 m away
## with the default profile). Check the distance if gameplay needs the exact point.
signal movement_finished
## Emitted instead of movement_finished when an order cannot be carried out (UnitMover.REASON_*).
signal movement_failed(reason: StringName)
signal passive_movement_started
signal passive_movement_finished

@export var team: int = 0
@export var is_active: bool = true
## Vision radius in world units, read by the VisionManager (M5).
@export var sight_range: int = 2
## Target extent (#380, TargetExtents): attacks measure range to the nearest point of this circle instead of the
## unit's position. World units (pixels in a pixel-scale world); 0 is a point.
@export_range(0, 100, 0.5, "or_greater") var target_radius: float = 0.0
## Target extent (#380): a rectangle centred on the entity, aligned with the axes, full width and height in world
## units. Vector2.ZERO is no rectangle.
@export var target_size: Vector2 = Vector2.ZERO
## See UnitEntity.movement_profile. Lengths are in pixels for a pixel-scale 2D world.
@export var movement_profile: MovementProfile
## See UnitEntity.navigation_profile; its dimension must be 2. Leave it empty for a ground unit.
@export var navigation_profile: NavigationProfile

var spatial: SpatialAdapter2D
var mover: UnitMover

var entity_id: int = EntityId.INVALID:
	set(_value):
		push_error("UnitEntity2D.entity_id is assigned by the EntityRegistry")
	get:
		return _entity_id

var _entity_id: int = EntityId.INVALID
var _registry: EntityRegistry
var _movement_system: MovementSystem


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_READY:
			_register_identity()
		NOTIFICATION_ENTER_TREE:
			if is_node_ready():
				_register_identity()
				_attach_movement()
		NOTIFICATION_EXIT_TREE:
			_unregister_identity()
			if _movement_system != null and is_instance_valid(_movement_system):
				_movement_system.unregister(mover)
			_movement_system = null


## The target layer (#338) of this unit: its navigation profile's domain mapped by
## TargetLayers.from_domain (ground without a profile). Override it for a game layer.
func get_target_layer() -> int:
	return TargetLayers.from_domain(navigation_profile.domain if navigation_profile != null else MovementDomain.GROUND)


## The scene tree warnings (#398): a unit needs a team, and valid 2D profiles.
func _get_configuration_warnings() -> PackedStringArray:
	return NodeWarnings.unit_problems(self, SpatialDimension.DIM_2D)


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	add_to_group("entities")
	add_to_group("units")
	spatial = SpatialAdapter2D.new(self)
	mover = UnitMover.new(spatial, movement_profile, navigation_profile)
	mover.finished.connect(movement_finished.emit)
	mover.failed.connect(movement_failed.emit)
	mover.passive_started.connect(passive_movement_started.emit)
	mover.passive_finished.connect(passive_movement_finished.emit)
	_attach_movement()


func has_entity_id() -> bool:
	return EntityId.is_valid(_entity_id)


## The first component under `Components` that is an instance of `type` (C-22), or null.
func get_component(type: Script) -> Node:
	return BaseComponent.find_on(self, type)


func has_component(type: Script) -> bool:
	return get_component(type) != null


## Moves to `movement_target` (global) along a navigation path. Replaces the current order; ends with
## movement_finished or movement_failed.
func move(movement_target: Vector2) -> void:
	if _movement_system == null:
		_attach_movement()
	if _movement_system == null:
		movement_failed.emit.call_deferred(UnitMover.REASON_NO_MOVEMENT_SYSTEM)
		return
	mover.request(movement_target)


## CommandManager recipient (C-06, #396): MOVE and ATTACK_MOVE walk to the target point (an attack-move
## walks like a move here; picking targets on the way is the AttackComponent's), STOP and HOLD stand still.
## ATTACK and FOLLOW are ignored. A unit with its own orders (states, abilities) overrides this method.
func _on_command_issued(command: String, target: Variant, _context: Dictionary) -> void:
	match command:
		"move", "attack_move":
			if target is Vector2:
				move(target)
		"stop", "hold":
			stop()


func stop() -> void:
	mover.stop()


func is_moving() -> bool:
	return mover != null and mover.is_moving()


func _attach_movement() -> void:
	if mover == null:
		return
	_movement_system = MovementSystem.find_for(self)
	if _movement_system != null:
		_movement_system.register(mover)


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
