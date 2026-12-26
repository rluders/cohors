@tool
@icon("res://addons/cohors/icons/unit.svg")
extends BaseEntity
class_name UnitEntity
## A 3D unit. Movement (C-09, M3-02) goes through a UnitMover on the (x, z) plane of a SpatialAdapter3D
## (C-03), stepped by the world's MovementSystem with paths from its navigation backend (C-07). No
## NavigationAgent3D is read. UnitEntity2D is the 2D variant and runs the same movement code.

## Emitted once per completed move order: when the unit is within arrival_tolerance of the goal, or
## when it is stuck anywhere inside arrival_radius of the goal (other units crowd it; up to 2 m away
## with the default profile). Check the distance if gameplay needs the exact point.
signal movement_finished
## Emitted when a move order cannot be carried out (reason: UnitMover.REASON_*), instead of
## movement_finished; the unit stays where it is.
signal movement_failed(reason: StringName)
## Emitted when the unit starts moving without an order (pushed by other units).
signal passive_movement_started
## Emitted when that passive movement stops, or an order starts.
signal passive_movement_finished

## Speed, acceleration, arrival, separation, avoidance, stuck prevention and facing smoothing. Units
## that share a profile are batched together; without one the unit uses MovementProfile.shared_default().
@export var movement_profile: MovementProfile
## Movement domain (M11-01) and navigation constraints of this unit: its `domain` selects the backend
## that answers its paths and keeps it on walkable space (ground, water, air, ...), and its dimension
## must be 3. Leave it empty for a ground unit.
@export var navigation_profile: NavigationProfile

var spatial: SpatialAdapter3D
var mover: UnitMover
var state_machine: StateMachine
var selectable : SelectableComponent

var _movement_system: MovementSystem


## The target layer (#338) of this unit: its navigation profile's domain mapped by
## TargetLayers.from_domain (ground without a profile). Override it for a game layer.
func get_target_layer() -> int:
	return TargetLayers.from_domain(navigation_profile.domain if navigation_profile != null else MovementDomain.GROUND)


func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	add_to_group("units")
	state_machine = get_node_or_null("StateMachine") as StateMachine
	spatial = SpatialAdapter3D.new(self)
	mover = UnitMover.new(spatial, movement_profile, navigation_profile)
	mover.finished.connect(movement_finished.emit)
	mover.failed.connect(movement_failed.emit)
	mover.passive_started.connect(passive_movement_started.emit)
	mover.passive_finished.connect(passive_movement_finished.emit)
	_attach_movement()


## The scene tree warnings (#398): a unit needs a team, and valid 3D profiles.
func _get_configuration_warnings() -> PackedStringArray:
	return NodeWarnings.unit_problems(self, SpatialDimension.DIM_3D)


func _enter_tree() -> void:
	if mover != null:
		_attach_movement()


func _exit_tree() -> void:
	if _movement_system != null and is_instance_valid(_movement_system):
		_movement_system.unregister(mover)
	_movement_system = null


## Moves to `movement_target` (global; the height is ignored) along a navigation path. Replaces the
## current order; ends with movement_finished or movement_failed.
func move(movement_target: Vector3) -> void:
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
			if target is Vector3:
				move(target)
		"stop", "hold":
			stop()


## Ends the current order without a signal and stands still.
func stop() -> void:
	mover.stop()


## True while a move order is pending or being followed.
func is_moving() -> bool:
	return mover != null and mover.is_moving()


func _attach_movement() -> void:
	_movement_system = MovementSystem.find_for(self)
	if _movement_system != null:
		_movement_system.register(mover)
