@tool
@icon("res://addons/cohors/icons/attack.svg")
extends BaseComponent
class_name AttackComponent
## Node-entity facade over the C# attack rules (C-16, M6-02). Target validation, the range check and the
## cooldown live in AttackBridge/AttackRules; this node reads positions and teams, forwards them, and
## publishes the outcome as signals and E-03 events. Damage goes through the target's
## DamageableComponent (M6-01), which emits E-04.
##
## Range is measured on the ground plane: (x, z) for Node3D entities, (x, y) for Node2D entities, and
## a target exactly at `attack_range` is in range. Target extents (#380): range is measured to the nearest point of
## an entity target's extent (TargetExtents: `target_radius` and `target_size`), so a building is reached from
## beside its wall; without one, to its position. The 3D height rule: height is ignored unless
## `max_height_difference` is set (>= 0), then the vertical gap must not exceed it. Target layers (#338):
## an entity target's layer (TargetLayers.of) must be in `target_layers`, checked before range.
## Line of fire (#351): with `requires_line_of_fire`, the straight segment from the owner to the target (to the
## nearest point of its extent, so a building does not block shots at itself) must be clear in `line_of_fire_geometry` (AttackRules.CheckLineOfFire, the rule AttackSystem uses), checked
## last, so a blocked shot never starts the cooldown. 3D uses the owner's and the target's `y`; 2D has no
## height axis, so both ends lie on `line_of_fire_plane_height`. No geometry bound fails closed.
## Target acquisition (#339): with a `stance` other than passive and an `acquisition` feed, an idle unit picks
## its own targets. The feed's step decides (TargetAcquisitionBridge: visible enemies on a weapon layer, nearest
## first, re-scanned every few ticks) and calls `follow_acquisition`: the component attacks a target in range,
## and asks the host to move with `acquisition_move_requested` (chase within the leash, or return to the
## anchor) and `acquisition_stopped`. A unit it hits with `try_attack` returns fire when that unit has a feed.
## Changing a weapon property keeps the running cooldown (#385): a changed `cooldown` scales the remaining
## time by new / old, so the progress stays the same (0 makes the unit ready). `reset_cooldown` ends it on purpose.
## Suppression (#453): with `suppression` above 0 and a `suppression_field`, every attack `try_attack` makes is
## reported as a shot at the target: the target and the enemies within `suppression_radius` of it gain suppression.
## A ProjectileAttackComponent's projectiles carry their own (`ProjectileData.suppression`).

## Emitted after `try_attack` attacked `target` and removed `applied` health (presentation hooks, e.g.
## CombatFx3D.watch).
signal attack_performed(target: Node, applied: int)
## Emitted when `try_attack` is refused. `reason` is an E-03 reason such as "out_of_range".
signal attack_failed(reason: String)
## Target acquisition (#339): the acquired target changed; null when the unit lost it.
signal target_acquired(target: Node)
## Target acquisition (#339): the unit should move to `ground` (the ground plane: (x, z) in 3D, (x, y) in 2D).
## `target` is the enemy to chase (follow it, it moves), or null to walk back to the anchor. Emitted when the
## action or the target changes, not every tick.
signal acquisition_move_requested(ground: Vector2, target: Node)
## Target acquisition (#339): the unit should stop moving (it reached range, or has nothing left to chase).
signal acquisition_stopped()
## `stance` changed (a HUD redraws it, #413). A switch to passive that drops the acquired target also emits
## `target_acquired(null)`.
signal stance_changed(stance: int)

## Maximum ground-plane distance, in world units, at which a target can be attacked.
@export_range(0, 100, 0.1, "or_greater") var attack_range: float = 10.0:
	set(value):
		attack_range = value
		_configure()
## Health removed per attack.
@export_range(0, 100, 1, "or_greater") var damage: int = 10:
	set(value):
		damage = value
		_configure()
## Damage type of every hit (#337): a name in the target's `DamageableComponent.damage_types`; empty is untyped.
@export var damage_type: StringName = &""
## Seconds between attacks. Changing it mid-cooldown scales the remaining time by new / old (#385).
@export_range(0, 10, 0.05, "or_greater") var cooldown: float = 1.0:
	set(value):
		cooldown = value
		_configure()
## Largest vertical gap an attack can bridge (3D); negative ignores height.
@export var max_height_difference: float = -1.0:
	set(value):
		max_height_difference = value
		_configure()
## Target layers this weapon may engage (#338): a TargetLayers mask. Unchecking a layer makes targets on it
## fail with "target_layer". The default accepts every layer; game layers (bits 8-31) are set from code.
@export_flags("Ground:1", "Water:2", "Air:4", "Structure:8") var target_layers: int = TargetLayers.ALL:
	set(value):
		target_layers = value
		_configure()
## Direct-fire weapon (M8-08): the shot must not cross an occluder whose top is above the segment. Fails
## with "line_of_fire_blocked", or "line_of_fire_unavailable" when it cannot be checked (no geometry bound,
## an endpoint off the grid, an occluder without a known top).
@export var requires_line_of_fire: bool = false:
	set(value):
		requires_line_of_fire = value
		_configure()
## 2D only: the height of the plane both ends of the shot lie on, compared with occluder tops (an aircraft's
## weapon flies above a ridge, a ground weapon below it). 3D ignores it and uses the entities' heights.
@export var line_of_fire_plane_height: float = 0.0
## Optional channel that receives ORDER_FAILED for refused attacks (E-03).
@export var event_channel: EventChannel
## Advance the cooldown in _physics_process. Turn it off to drive tick() yourself (tests, a fixed-tick world).
@export var auto_step := true
@export_group("Target acquisition")
## How the unit picks targets without an order (#339). Passive (the default) never acquires; the others need
## an `acquisition` feed. See UnitStances.
@export var stance: UnitStances.Stance = UnitStances.Stance.PASSIVE:
	set(value):
		var changed := stance != value
		stance = value
		_sync_acquisition()
		if changed:
			stance_changed.emit(stance)
## Aggressive scan radius in world units; 0 uses `attack_range`. Other stances scan their weapon range.
@export_range(0, 100, 0.1, "or_greater") var acquisition_radius: float = 0.0:
	set(value):
		acquisition_radius = value
		_sync_acquisition()
## Aggressive chase limit: a target farther than leash + `attack_range` from the anchor is dropped.
@export_range(0, 100, 0.1, "or_greater") var leash: float = 0.0:
	set(value):
		leash = value
		_sync_acquisition()
## Defensive chase limit, usually shorter than `leash`.
@export_range(0, 100, 0.1, "or_greater") var defensive_leash: float = 0.0:
	set(value):
		defensive_leash = value
		_sync_acquisition()
@export_group("Suppression")
## Suppression (#453) each attack adds to its target, 0 to 1, before the target's resistance and the game's hit
## multiplier. 0 (the default) suppresses nobody. Needs `suppression_field`.
@export_range(0.0, 1.0, 0.01) var suppression: float = 0.0
## Other entities within this distance (3D) of the target gain the same suppression (a near miss); 0 reaches the
## target only.
@export_range(0, 100, 0.1, "or_greater") var suppression_radius: float = 0.0
@export_group("")
## The SuppressionBridge `try_attack` reports its shots to (#453), optional. Set it from code.
var suppression_field: SuppressionBridge
## The TargetAcquisitionFeed that decides for this unit (#339), optional. Set it from code.
var acquisition: TargetAcquisitionFeed:
	set(value):
		if acquisition != null and acquisition != value:
			acquisition.remove_component(self)
		acquisition = value
		_sync_acquisition()
## A ContainmentBridge, optional (M9-02): a target inside a container cannot be attacked ("target_missing").
var containment: RefCounted
## The direct-fire geometry `requires_line_of_fire` reads: a LineOfFireBridge or an
## EnvironmentGeometryRuntime (its committed snapshot). Null fails closed.
var line_of_fire_geometry: Object

var _bridge := AttackBridge.new()
# The last acquisition decision handed over by the feed, so signals fire on changes only.
var _acquired: Node
var _acquisition_action := UnitStances.Action.IDLE


func _ready() -> void:
	super()
	_configure()


## The scene tree warnings (#398): an armed entity needs a DamageableComponent, or the other side has
## nothing to hit ("target_missing") and it never dies.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := super()
	NodeWarnings.add(warnings, NodeWarnings.missing_component(owner, DamageableComponent, "enemies cannot attack it back (target_missing) and it never dies"))
	return warnings


## Quick fix (#398): add the missing DamageableComponent.
func get_configuration_fixes() -> Array[Dictionary]:
	var fixes := super()
	NodeWarnings.add_fix(fixes, NodeWarnings.add_component_fix(owner, DamageableComponent))
	return fixes


func _enter_tree() -> void:
	if is_node_ready():
		_sync_acquisition()


func _exit_tree() -> void:
	if acquisition != null:
		acquisition.remove_component(self)


func _physics_process(delta: float) -> void:
	if auto_step and not Engine.is_editor_hint():
		tick(delta)


## One attack step: advances the cooldown by `delta` seconds. Runs in _physics_process while `auto_step` is
## on; turn `auto_step` off and call it from your own fixed tick instead.
func tick(delta: float) -> void:
	_bridge.tick(delta)


func get_cooldown_remaining() -> float:
	return _bridge.get_cooldown_remaining()


## Ends the running cooldown on purpose: the next attack is allowed at once.
func reset_cooldown() -> void:
	_bridge.reset_cooldown()


## True when the nearest point of `target`'s extent (#380; its position without one) is within `attack_range`.
func target_in_range(target: Node) -> bool:
	return _bridge.in_range(_ground_of(owner), _ground_of(target), TargetExtents.radius_of(target),
		TargetExtents.size_of(target))


func surface_in_range(point: Vector3) -> bool:
	return in_range(Vector2(point.x, point.z))


## True when the ground point `target_ground` is within `attack_range`.
func in_range(target_ground: Vector2) -> bool:
	return _bridge.in_range(_ground_of(owner), target_ground, 0.0, Vector2.ZERO)


## "" when `target` (an entity node) can be attacked now, otherwise the reason: attacker_downed (this unit is
## down, #455), no_target, target_missing (also for a target inside a container), target_dead, target_friendly,
## target_layer, out_of_range, height_out_of_range, on_cooldown, line_of_fire_blocked or line_of_fire_unavailable.
## A downed target (#455) can be attacked: the hit adds to the damage that finishes it.
func check_target(target: Node) -> String:
	if DownedComponent.is_entity_downed(owner):
		return "attacker_downed"
	if target == null or not is_instance_valid(target):
		return "no_target"
	var damageable := BaseComponent.find_on(target, DamageableComponent) as DamageableComponent
	if damageable == null or (containment != null and not containment.is_spatial(_entity_id_of(target))):
		return "target_missing"
	return _bridge.check(_ground_of(owner), _height_of(owner), _team_of(owner),
		_ground_of(target), _height_of(target), _team_of(target), damageable.is_alive(), true,
		TargetLayers.of(target), line_of_fire_geometry, TargetExtents.radius_of(target), TargetExtents.size_of(target))


## Like check_target, for a shared AttackTarget (any entity, or a point).
func check_attack_target(target: AttackTarget) -> String:
	if DownedComponent.is_entity_downed(owner):
		return "attacker_downed"
	if target == null or not target.has_target():
		return "no_target"
	if target.get_target_entity() != null:
		return check_target(target.get_target_entity())
	var point := target.get_target_position()
	return _bridge.check(_ground_of(owner), _height_of(owner), _team_of(owner),
		Vector2(point.x, point.z), point.y if owner is Node3D else line_of_fire_plane_height, -1, true, false,
		TargetLayers.GROUND, line_of_fire_geometry, 0.0, Vector2.ZERO)


## Attacks `target` once if it is valid, in range and off cooldown. Returns the damage applied, or 0
## after emitting `attack_failed` (and ORDER_FAILED, except for cooldown, which is not an order error).
func try_attack(target: Node) -> int:
	var reason := check_target(target)
	if not reason.is_empty():
		_fail(reason, target)
		return 0
	_bridge.start()
	# Read before the damage, which may free the target.
	var target_id := _entity_id_of(target)
	var impact := _simulation_position_of(target)
	var damageable := BaseComponent.find_on(target, DamageableComponent) as DamageableComponent
	var applied := damageable.apply_damage(_bridge.get_damage(), _entity_id_of(owner), damage_type,
		DamageableComponent.DamageSource.ATTACK)
	if suppression > 0.0 and suppression_field != null:
		suppression_field.report_shot(_entity_id_of(owner), _team_of(owner), target_id, impact, suppression,
			suppression_radius)
	attack_performed.emit(target, applied)
	# Return fire (#339): the victim's feed takes this unit as its target when it has none.
	var victim := BaseComponent.find_on(target, AttackComponent) as AttackComponent
	if victim != null and victim.acquisition != null and is_instance_valid(target):
		victim.acquisition.notify_attacked(_entity_id_of(target), _entity_id_of(owner))
	return applied


## The TargetAcquisitionBridge unit settings of this component (#339).
func acquisition_settings() -> Dictionary:
	return {"stance": stance, "range": attack_range, "target_layers": target_layers,
		"acquisition_radius": acquisition_radius, "leash": leash, "defensive_leash": defensive_leash}


## Called by the TargetAcquisitionFeed with this unit's decision for the tick (#339): attacks `target` when the
## action is ATTACK and the attack rules accept it now (a cooldown or a blocked line of fire just waits), and
## emits target_acquired, acquisition_move_requested and acquisition_stopped when the decision changes.
func follow_acquisition(action: int, target: Node, ground: Vector2) -> void:
	var target_changed := target != _acquired
	if target_changed:
		_acquired = target
		target_acquired.emit(target)
	var was_moving := _acquisition_action == UnitStances.Action.CHASE or _acquisition_action == UnitStances.Action.RETURN
	var moving := action == UnitStances.Action.CHASE or action == UnitStances.Action.RETURN
	if moving and (action != _acquisition_action or target_changed):
		acquisition_move_requested.emit(ground, target if action == UnitStances.Action.CHASE else null)
	elif was_moving and not moving:
		acquisition_stopped.emit()
	_acquisition_action = action
	if action == UnitStances.Action.ATTACK and target != null and check_target(target).is_empty():
		_attack_acquired(target)


## How an acquired target is attacked once the rules accept it (#339): `try_attack`. Subclasses use their own
## attack (MeleeAttackComponent.attack, ProjectileAttackComponent's launch).
func _attack_acquired(target: Node) -> void:
	try_attack(target)


## The current acquired target (#339), or null.
func get_acquired_target() -> Node:
	return _acquired if _acquired != null and is_instance_valid(_acquired) else null


func _configure() -> void:
	_bridge.configure(attack_range, damage, cooldown, max_height_difference, target_layers, requires_line_of_fire)
	_sync_acquisition()


# Joins or leaves the feed: only a unit with a stance other than passive, in a running scene, is driven.
func _sync_acquisition() -> void:
	if acquisition == null or Engine.is_editor_hint() or not is_inside_tree():
		return
	if stance == UnitStances.Stance.PASSIVE:
		acquisition.remove_component(self)
		var had_target := _acquired != null
		_acquired = null
		_acquisition_action = UnitStances.Action.IDLE
		if had_target:
			target_acquired.emit(null)
	else:
		acquisition.add_component(self)


func _fail(reason: String, target: Node) -> void:
	attack_failed.emit(reason)
	if event_channel == null or reason == "on_cooldown":
		return
	var other := _entity_id_of(target) if target != null and is_instance_valid(target) else EntityId.INVALID
	event_channel.emit(GameEvent.create(GameEvents.ORDER_FAILED, _entity_id_of(owner), other, null,
		{"reason": reason}))


static func _ground_of(node: Node) -> Vector2:
	if node is Node3D:
		return Vector2(node.global_position.x, node.global_position.z)
	if node is Node2D:
		return node.global_position
	return Vector2.ZERO


# Simulation space (#453): x and z are the ground plane, y is height; 2D is (x, 0, y).
static func _simulation_position_of(node: Node) -> Vector3:
	if node is Node3D:
		return node.global_position
	if node is Node2D:
		return Vector3(node.global_position.x, 0.0, node.global_position.y)
	return Vector3.ZERO


## The height a check uses: `y` in 3D; in 2D (no height axis) the line-of-fire plane, the same for both
## ends, so the height rule sees no gap.
func _height_of(node: Node) -> float:
	return node.global_position.y if node is Node3D else line_of_fire_plane_height


static func _team_of(node: Node) -> int:
	return node.team if node != null and "team" in node else -1


static func _entity_id_of(node: Node) -> int:
	return node.entity_id if node != null and "entity_id" in node else EntityId.INVALID
