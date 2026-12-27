@tool
@icon("res://addons/cohors/icons/downed.svg")
extends BaseComponent
class_name DownedComponent
## A downed state between alive and destroyed (#455), opt-in per entity: with this node next to the entity's
## DamageableComponent, the hit that takes health to 0 puts the entity down instead of destroying it. The rules
## (timer, finishing damage, rescue work, the health it comes back with) live in the C# DamageModel; this node holds
## the authored values, checks the rescuers each tick (alive, not down, same team, in range, not inside a container)
## and hands the state out as signals and reads.
##
## While down: the bleed-out timer runs in ticks; the CommandValidator refuses orders and abilities for the unit
## (`recipient_downed`); its AttackComponent does not attack; a TargetAcquisitionFeed does not pick it as a target
## unless `targetable_while_downed` (an explicit attack still reaches it); damage adds up and above `finish_damage`
## finishes it. A rescuer that `begin_rescue`s stops the timer; when the work is done the entity is back with
## `rescue_health_share` of its health. ENTITY_DESTROYED comes once, when it bleeds out or is finished off, with the
## one that put it down as the killer. How a downed unit looks (an animation, a stretcher) belongs to the game.
##
## Containment works as for any entity: a transport can load a downed unit (ContainmentBridge.enter). The timer keeps
## running inside; a rescue needs both ends outside a container (set `containment`).
##
## Removing the component while its entity is down ends the episode (#478): unless it is back in the tree by the end
## of the frame (reparenting keeps the episode), the entity is lost as if it bled out, ENTITY_DESTROYED once with who
## put it down as the killer and cause "component_removed" (and `lost` if the component still exists). Removing the
## whole entity from the tree keeps the episode for when it comes back.

## The hit from `source` took health to 0: the entity is down.
signal downed(source: int)
## The rescue was done: the entity is back. `rescuer` is the first rescuer still working.
signal rescued(rescuer: int)
## The downed entity was destroyed: it bled out (`cause` "bled_out"), was finished off ("finished") or lost this
## component while down ("component_removed", #478). `killer` is who put it down.
signal lost(killer: int, cause: StringName)
## `rescuer` started working on this entity.
signal rescue_started(rescuer: int)
## `rescuer` stopped before the work was done. `reason`: "stopped" (end_rescue), "out_of_range", "rescuer_gone",
## "rescuer_dead", "rescuer_downed", "rescuer_hostile" (a team changed) or "contained".
signal rescue_interrupted(rescuer: int, reason: StringName)
## A hit reached the entity while it was down (`amount` resolved, added to the damage that finishes it).
signal damaged_while_down(amount: int, source: int)

## Ticks without a rescuer before the downed entity is destroyed (at 30 Hz, 600 is 20 s). 0: no timer, it stays down
## until it is rescued or finished off.
@export_range(0, 3600, 1, "or_greater") var bleed_out_ticks := 600:
	set(value):
		bleed_out_ticks = value
		_configure()
## Damage the downed entity takes before it is finished off: the hit that takes the total above this destroys it.
## 0: any hit finishes it. -1: damage never does.
@export_range(-1, 1000, 1, "or_greater") var finish_damage := 0:
	set(value):
		finish_damage = value
		_configure()
## Ticks of rescue work that bring the entity back (any number of rescuers work at the same speed).
@export_range(1, 3600, 1, "or_greater") var rescue_ticks := 90:
	set(value):
		rescue_ticks = value
		_configure()
## Share of the maximum health a rescued entity comes back with (at least 1).
@export_range(0.0, 1.0, 0.01) var rescue_health_share := 0.25:
	set(value):
		rescue_health_share = value
		_configure()
## When the last rescuer stops before the work is done: on, the next rescue starts again from zero; off, it continues.
@export var restart_interrupted_rescue := false:
	set(value):
		restart_interrupted_rescue = value
		_configure()
## How far a rescuer may stand from the entity, on the ground plane ((x, z) in 3D, (x, y) in 2D).
@export_range(0.0, 20.0, 0.1, "or_greater") var rescue_range := 1.5
## When on, target acquisition may still pick the downed entity as a target.
@export var targetable_while_downed := false
## When off, a downed entity does not count: it sees nothing (VisionManager), its population leaves its team's
## numbers (`population`) and it counts as lost for the match rules (`match_rules`) until it is rescued.
@export var counts_while_downed := true
## Run tick() in _physics_process. Turn it off to drive tick() from your own fixed step (replays, a fixed-tick world).
@export var auto_step := true

# Loaded by path, never named: DamageableComponent names C# bridge types, and DownedComponent is named by scripts the
# editor compiles on a clean install before the C# assembly is built (VisionManager, CommandValidator, #370).
const DAMAGEABLE_COMPONENT_PATH := "res://addons/cohors/features/combat/damageable_component.gd"
const ATTACK_COMPONENT_PATH := "res://addons/cohors/features/combat/attack_component.gd"

## The DamageableComponent this opts in; null finds the entity's own (BaseComponent.find_on).
var damageable: Node
## A ContainmentBridge, optional (M9-02): no rescue while the entity or the rescuer is inside a container.
var containment: RefCounted
## A PopulationModule, optional (#343): with `counts_while_downed` off the downed entity is taken out of its team's
## numbers (`set_counted`) and put back when it is rescued. The host still adds and removes it as usual.
var population: RefCounted
## A MatchRulesBridge, optional (#345): with `counts_while_downed` off the downed entity is reported downed
## (`report_downed`) and rescued (`report_rescued`). The host still reports its destruction as usual.
var match_rules: RefCounted

# Rescuer EntityId -> its Node, in the order they started (the model holds the same order).
var _rescuers: Dictionary = {}
var _registered := false
# True while this component took the downed entity out of the population and match counts, so a rescue puts it
# back even if `counts_while_downed` changed in between.
var _excluded := false


func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	if damageable == null:
		damageable = BaseComponent.find_on(owner, load(DAMAGEABLE_COMPONENT_PATH))
	if damageable == null:
		push_error("DownedComponent: %s has no DamageableComponent." % owner)
		return
	_registered = true
	_configure()


func _exit_tree() -> void:
	if _registered and is_instance_valid(damageable):
		damageable.clear_downed(self)
	_registered = false


func _enter_tree() -> void:
	if is_node_ready() and not _registered and is_instance_valid(damageable):
		_registered = true
		_configure()


func _physics_process(_delta: float) -> void:
	if auto_step and not Engine.is_editor_hint():
		tick()


## One simulation tick: drops the rescuers that can no longer work (rescue_interrupted), then runs the rescue or the
## bleed-out timer. Runs in _physics_process while `auto_step` is on.
func tick() -> void:
	if not is_downed():
		return
	for id: int in _rescuers.keys():
		if not _rescuers.has(id):
			continue  # an earlier rescue_interrupted handler ended it, or finished the unit
		var reason := _rescuer_problem(_rescuers[id])
		if not reason.is_empty():
			_stop(id, reason)
	damageable.tick_downed()


## True between the hit that put the entity down and its rescue or loss.
func is_downed() -> bool:
	return _registered and damageable.is_downed()


## Ticks left before the entity bleeds out (paused while it is rescued); -1 when it is not down or has no timer.
func get_ticks_left() -> int:
	return _model().get_bleed_out_ticks_left() if is_downed() else -1


## Ticks of rescue work still needed; -1 when it is not down.
func get_rescue_ticks_left() -> int:
	return _model().get_rescue_ticks_left() if is_downed() else -1


## Rescue work done, 0..1 (for a progress bar).
func get_rescue_progress() -> float:
	return _model().get_rescue_progress() if is_downed() else 0.0


## The first rescuer still working (its EntityId), or EntityId.INVALID.
func get_rescuer() -> int:
	return _model().get_rescuer() if is_downed() else EntityId.INVALID


## Every rescuer working, in the order they started.
func get_rescuers() -> PackedInt64Array:
	return PackedInt64Array(_model().get_rescuers()) if is_downed() else PackedInt64Array()


## Who put the entity down (it gets the kill if the entity is lost), or EntityId.INVALID.
func get_downed_by() -> int:
	return _model().get_downed_by() if is_downed() else EntityId.INVALID


## Damage taken while down.
func get_downed_damage() -> int:
	return _model().get_downed_damage() if is_downed() else 0


## "" when `rescuer` (an entity node) can rescue this entity now, otherwise the reason: not_downed, no_rescuer,
## rescuer_is_target, rescuer_hostile (another team), rescuer_dead, rescuer_downed, contained, out_of_range or
## already_rescuing.
func check_rescue(rescuer: Node) -> String:
	if not is_downed():
		return "not_downed"
	if rescuer == null or not is_instance_valid(rescuer) or not EntityId.is_valid(BaseComponent.entity_id_of(rescuer)):
		return "no_rescuer"
	if rescuer == owner:
		return "rescuer_is_target"
	if not "team" in rescuer or rescuer.team != owner.team:
		return "rescuer_hostile"
	if _rescuers.has(BaseComponent.entity_id_of(rescuer)):
		return "already_rescuing"
	return _rescuer_problem(rescuer)


## `rescuer` starts working on this entity: the timer stops while at least one rescuer works. Returns "" or the
## check_rescue reason. Each tick the rescuer is checked again; it stops on its own when it dies, goes down, leaves
## the range or enters a container.
func begin_rescue(rescuer: Node) -> String:
	var reason := check_rescue(rescuer)
	if not reason.is_empty():
		return reason
	var id := BaseComponent.entity_id_of(rescuer)
	if not _model().start_rescue(id):
		return "already_rescuing"
	_rescuers[id] = rescuer
	rescue_started.emit(id)
	return ""


## `rescuer` stops working (it was ordered away). False when it was not working on this entity.
func end_rescue(rescuer: Node) -> bool:
	var id := BaseComponent.entity_id_of(rescuer)
	if not _rescuers.has(id):
		return false
	_stop(id, &"stopped")
	return true


## True when `entity` has a DownedComponent and is down.
static func is_entity_downed(entity: Node) -> bool:
	var component := BaseComponent.find_on(entity, DownedComponent) as DownedComponent
	return component != null and component.is_downed()


## False when `entity` is down and does not count (`counts_while_downed` off): vision, population and match rules
## leave it out.
static func counts(entity: Node) -> bool:
	var component := BaseComponent.find_on(entity, DownedComponent) as DownedComponent
	return component == null or component.counts_while_downed or not component.is_downed()


## False when `entity` is down and not `targetable_while_downed`: target acquisition leaves it out.
static func is_targetable(entity: Node) -> bool:
	var component := BaseComponent.find_on(entity, DownedComponent) as DownedComponent
	return component == null or component.targetable_while_downed or not component.is_downed()


## Called by the DamageableComponent: the hit from `source` put the entity down. Bookkeeping only; the
## DamageableComponent then publishes ENTITY_DOWNED and calls announce_downed(). A move in progress ends (the
## owner's stop(), as UnitEntity and UnitEntity2D have), so the unit stays where it fell, and its attack drops the
## acquisition it was following, so it starts afresh after a rescue.
func notify_downed(_source: int) -> void:
	_rescuers.clear()
	if owner != null and owner.has_method(&"stop"):
		owner.stop()
	var attack: Node = BaseComponent.find_on(owner, load(ATTACK_COMPONENT_PATH))
	if attack != null:
		attack.follow_acquisition(UnitStances.Action.IDLE, null, Vector2.ZERO)
	if not counts_while_downed:
		var id := BaseComponent.entity_id_of(owner)
		if population != null:
			population.set_counted(id, false)
		if match_rules != null:
			match_rules.report_downed(id)
		_excluded = population != null or match_rules != null


## Called by the DamageableComponent after ENTITY_DOWNED: emits `downed`.
func announce_downed(source: int) -> void:
	downed.emit(source)


## Called by the DamageableComponent: a hit reached the downed entity.
func notify_damage(amount: int, source: int) -> void:
	damaged_while_down.emit(amount, source)


## Called by the DamageableComponent: the rescue was done. Bookkeeping only; announce_rescued() emits `rescued`
## after ENTITY_RESCUED is published.
func notify_rescued(_rescuer: int) -> void:
	_rescuers.clear()
	if _excluded:
		var id := BaseComponent.entity_id_of(owner)
		if population != null:
			population.set_counted(id, true)
		if match_rules != null:
			match_rules.report_rescued(id)
		_excluded = false


## Called by the DamageableComponent after ENTITY_RESCUED: emits `rescued`.
func announce_rescued(rescuer: int) -> void:
	rescued.emit(rescuer)


## Called by the DamageableComponent: the downed entity was destroyed.
func notify_lost(killer: int, cause: StringName) -> void:
	_rescuers.clear()
	_excluded = false  # the host removes a destroyed entity from the counts as usual
	lost.emit(killer, cause)


func _stop(id: int, reason: StringName) -> void:
	_rescuers.erase(id)
	_model().stop_rescue(id)
	rescue_interrupted.emit(id, reason)


# "" while `rescuer` can keep working, otherwise why it cannot. Untyped: a freed rescuer node arrives here too.
func _rescuer_problem(rescuer: Variant) -> StringName:
	if not is_instance_valid(rescuer) or not rescuer is Node or not rescuer.is_inside_tree():
		return &"rescuer_gone"
	var health: Node = BaseComponent.find_on(rescuer, load(DAMAGEABLE_COMPONENT_PATH))
	if health != null and not health.is_alive():
		return &"rescuer_dead"
	if health != null and health.is_downed():
		return &"rescuer_downed"
	if not "team" in rescuer or rescuer.team != owner.team:
		return &"rescuer_hostile"  # the ownership service changed a team during the rescue
	if containment != null and (not containment.is_spatial(BaseComponent.entity_id_of(owner))
			or not containment.is_spatial(BaseComponent.entity_id_of(rescuer))):
		return &"contained"
	if _ground_of(owner).distance_to(_ground_of(rescuer)) > rescue_range:
		return &"out_of_range"
	return &""


# A node's position on the ground plane ((x, z) in 3D), as AttackComponent measures ranges.
static func _ground_of(node: Node) -> Vector2:
	if node is Node3D:
		return Vector2(node.global_position.x, node.global_position.z)
	if node is Node2D:
		return node.global_position
	return Vector2.ZERO


# The DamageModelBridge behind the DamageableComponent, reached dynamically: its type is C#, and naming it here would
# stop this script (and everything that names DownedComponent, such as VisionManager and the editor gizmos) from
# compiling on a clean install before the C# assembly is built (#370).
func _model() -> Object:
	return damageable.call(&"get_model")


func _configure() -> void:
	if not _registered or not is_instance_valid(damageable):
		return
	damageable.set_downed(self, {
		"bleed_out_ticks": bleed_out_ticks,
		"finish_damage": finish_damage,
		"rescue_ticks": rescue_ticks,
		"rescue_health_share": rescue_health_share,
		"restart_interrupted": restart_interrupted_rescue,
	})
