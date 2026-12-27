@tool
@icon("res://addons/cohors/icons/damageable.svg")
extends BaseComponent
class_name DamageableComponent
## Node-entity facade over the C# damage model (C-16, M6-01). Every health rule (clamping, overkill,
## death once, repair limits) lives in DamageModelBridge/DamageModel; this node only forwards calls
## and publishes the results as signals and E-04 events. The owner can be any 2D or 3D entity node that
## exposes `entity_id` and `team` (BaseEntity is one such node).
## Absorption layers (#378): a ShieldComponent on the same entity adds a layer that takes hits before
## health. A hit then publishes DAMAGE_ABSORBED per layer it reached and SHIELD_BROKEN for the layer it took
## to zero, before DAMAGE_APPLIED (which keeps meaning "health removed"). Both carry the hit's `damage_type`
## and `kind` (#393), so a presenter can react to a hit the shield took whole.
## Downed state (#455): a DownedComponent on the same entity opts it in. The hit that takes health to 0 then
## publishes ENTITY_DOWNED instead of ENTITY_DESTROYED; the entity stays alive (`is_alive()`) and `is_downed()`.
## ENTITY_DESTROYED (and `on_destroyed`) still come exactly once, when it bleeds out or is finished off, with the
## one that put it down as the killer. Without a DownedComponent nothing changes.
## A DownedComponent removed while its entity is down (freed, or out of the tree without coming back by the end of the
## frame) ends the episode through the same loss: ENTITY_DESTROYED once, cause "component_removed" (#478). Reparenting
## it (exit and enter in the same frame) keeps the episode.

## Which path a hit came from (the C# DamageSourceKind values). A damage type table may be read per path
## by a C# resolver; the shipped DamageTypeMatrixResource treats every path the same.
enum DamageSource { ATTACK = 0, PROJECTILE = 1, ABILITY = 2, AREA = 3 }
## What current health becomes when the maximum changes (#445; the C# MaxHealthPolicy values).
## KEEP_AMOUNT keeps it, clamped to the new maximum; KEEP_RATIO keeps its fraction of the maximum (rounded
## half away from zero); ADD_DIFFERENCE adds the change of the maximum.
enum MaxHealthPolicy { KEEP_AMOUNT = 0, KEEP_RATIO = 1, ADD_DIFFERENCE = 2 }

## Emitted when damage is applied (shim for one milestone; prefer `event_channel`).
signal on_damage(damage: int)
## Emitted once when the entity is destroyed: health reached 0, or a downed entity was lost (#455) (shim for one
## milestone; prefer `event_channel`).
signal on_destroyed()
## Emitted when set_max_health() (or setting `max_health` after `_ready`) changed the maximum or the current
## health, with the values after the change (#445), right after MAX_HEALTH_CHANGED is published on `event_channel`.
signal max_health_changed(max_health: int, current_health: int)

## Maximum health value for this entity. Setting it after `_ready` is set_max_health(value) with the
## default policy, KEEP_RATIO: a unit at 50 of 100 is at 75 of 150. It then reads the model's maximum
## (at least 1 while the entity lives).
@export_range(0, 100, 1, "or_greater") var max_health : int = 100:
	set(value):
		if not _configured or _applying_max:
			max_health = value
			return
		set_max_health(value)
## Whether this entity can be repaired after taking damage
@export var is_repairable : bool = true
## Optional combat channel that receives DAMAGE_APPLIED and ENTITY_DESTROYED (E-04).
@export var event_channel : EventChannel
## Optional damage type table (#337). With it, every hit is multiplied by the cell of its damage type and
## this entity's `armor_class`, rounded once and floored at the table's minimum. Without it, damage types
## are ignored and the raw amount is applied.
@export var damage_types : DamageTypeMatrixResource:
	set(value):
		damage_types = value
		_configure_types()
## This entity's armor class: a name in `damage_types.ArmorClasses`; empty means no armor (unmodified damage).
@export var armor_class : StringName = &"":
	set(value):
		armor_class = value
		_configure_types()

var _model := DamageModelBridge.new()
# Layer key -> ShieldComponent (#378).
var _shields: Dictionary = {}
var _next_layer := 1
# The DownedComponent that opted this entity in (#455), and the hit that put it down.
var _downed: Node
var _downed_type := &""
var _downed_kind := DamageSource.ATTACK
var _configured := false
var _applying_max := false
# Max-health changes waiting to be announced, and whether they are being announced (#445): a change made by a
# MAX_HEALTH_CHANGED subscriber or a max_health_changed handler is announced after the one in progress.
var _max_notices: Array[Dictionary] = []
var _announcing_max := false
# The DownedComponent that left while the entity was down (#478), so its `lost` still fires if it outlives the loss.
var _removed_downed: WeakRef

var current_health : int :
	get:
		return _model.get_current_health()


func _ready() -> void:
	assert(BaseComponent.is_entity(owner), "DamageableComponent's owner must expose `entity_id` and `team` (a BaseEntity, or any 2D/3D node that meets the minimal entity contract).")
	_model.configure(max_health, is_repairable)  # After all properties are set
	max_health = _model.get_max_health()  # A negative export is 0 in the model.
	_configured = true
	_configure_types()


func _enter_tree() -> void:
	# Back in the tree while down without a DownedComponent (it was freed while the entity was out of the tree): the
	# episode has no driver left (#478).
	if not Engine.is_editor_hint() and _model.is_downed() and _downed == null:
		_resolve_driverless_downed.call_deferred()


## Applies damage and returns the health actually removed. `amount` is the raw damage; `source` is the
## attacker's EntityId or EntityId.INVALID; `damage_type` a name in `damage_types` (empty = untyped) and
## `kind` the path it came from. With `damage_types` set the amount is resolved once (see the property).
## Dead entities and resolved amounts <= 0 return 0 and emit nothing. DAMAGE_APPLIED and ENTITY_DESTROYED
## carry `damage_type` (as passed, empty = untyped) and `kind` in their payload (#375), as do DAMAGE_ABSORBED
## and SHIELD_BROKEN (#393).
## A downed entity (#455) has no health to remove: a hit returns 0, adds to the damage taken while down
## (DownedComponent.damaged_while_down) and, above the component's `finish_damage`, destroys it.
func apply_damage(amount: int, source: int = EntityId.INVALID, damage_type: StringName = &"",
		kind: DamageSource = DamageSource.ATTACK) -> int:
	var result: Dictionary = _model.apply_typed_damage(amount, source, BaseComponent.entity_id_of(owner),
		damage_type, kind)
	for hit: Dictionary in result["layers"]:
		var key: int = hit["layer"]
		_publish(GameEvents.DAMAGE_ABSORBED, source, {
			"amount": hit["absorbed"], "layer": key, "remaining": hit["remaining"],
			"damage_type": damage_type, "kind": kind,
		})
		if hit["broken"]:
			_publish(GameEvents.SHIELD_BROKEN, source, {"layer": key, "damage_type": damage_type, "kind": kind})
		var shield: Node = _shields.get(key)
		if shield != null:
			shield.notify_hit(hit["absorbed"], source, hit["broken"])
	var applied: int = result["applied"]
	if applied > 0:
		on_damage.emit(applied)
		_publish(GameEvents.DAMAGE_APPLIED, source, {
			"amount": applied, "overkill": result["overkill"], "remaining": result["remaining"],
			"damage_type": damage_type, "kind": kind,
		})
	var downed_damage: int = result["downed_damage"]
	if downed_damage > 0 and _downed != null:
		_downed.notify_damage(downed_damage, source)
	if result["downed"]:
		_downed_type = damage_type
		_downed_kind = kind
		# The component's bookkeeping first, so an ENTITY_DOWNED subscriber that begins a rescue keeps it.
		if _downed != null:
			_downed.notify_downed(source)
		_publish(GameEvents.ENTITY_DOWNED, source, {"damage_type": damage_type, "kind": kind})
		# The node signal after the event, so a handler that changes the state again publishes after it.
		if _downed != null:
			_downed.announce_downed(source)
	elif result["destroyed"]:
		if downed_damage > 0:
			_lose(result["killer"], &"finished", source, _downed)
		else:
			on_destroyed.emit()
			_publish(GameEvents.ENTITY_DESTROYED, source, {"damage_type": damage_type, "kind": kind})
	return applied


## Restores health up to max_health; returns the health restored.
func repair(amount: int) -> int:
	_model.set_repairable(is_repairable)
	return _model.repair(amount)


## Changes the maximum health in place (#445): shields, their values, armor and damage types stay.
## `policy` says what current health becomes (see MaxHealthPolicy). It never kills and never revives: a
## living entity keeps at least 1 health, a dead or downed (#455) one stays at 0. Emits `max_health_changed` and publishes
## MAX_HEALTH_CHANGED (not DAMAGE_APPLIED) when the maximum or current health changed. Before `_ready` it
## only sets `max_health`, and the entity starts at full health.
func set_max_health(value: int, policy: MaxHealthPolicy = MaxHealthPolicy.KEEP_RATIO) -> void:
	if not _configured:
		max_health = value
		return
	var previous_max: int = _model.get_max_health()
	var previous_health: int = _model.get_current_health()
	var changed: bool = _model.set_max_health(value, policy)
	_applying_max = true
	max_health = _model.get_max_health()
	_applying_max = false
	if not changed:
		return
	# Captured now and announced in order, each event before its signal: a change made by a listener (an event
	# subscriber or a signal handler) is queued and announced after this one, never in the middle of it.
	_max_notices.append({
		"max_health": max_health, "current_health": current_health,
		"previous_max_health": previous_max, "previous_health": previous_health,
	})
	if _announcing_max:
		return
	_announcing_max = true
	while not _max_notices.is_empty():
		var notice: Dictionary = _max_notices.pop_front()
		_publish(GameEvents.MAX_HEALTH_CHANGED, EntityId.INVALID, notice)
		max_health_changed.emit(notice["max_health"], notice["current_health"])
	_announcing_max = false


## False once the entity is destroyed. A downed entity (#455) is alive.
func is_alive() -> bool:
	return _model.is_alive()


## True between the hit that put the entity down and its rescue or loss (#455).
func is_downed() -> bool:
	return _model.is_downed()


## Called by a DownedComponent: opts this entity into the downed state with `rules`
## (DamageModelBridge.configure_downed keys). One DownedComponent per entity.
func set_downed(component: Node, rules: Dictionary) -> void:
	_downed = component
	_model.configure_downed(rules)


## Called by a DownedComponent leaving the entity: health at 0 destroys it again. A downed entity stays down until
## the end of the frame: unless a DownedComponent opted it in again by then (reparenting), it is lost with cause
## "component_removed" (#478).
func clear_downed(component: Node) -> void:
	if _downed == component:
		_downed = null
		_model.clear_downed()
		if _model.is_downed():
			_removed_downed = weakref(component)
			_resolve_driverless_downed.call_deferred()


## The model behind this component, for reads and for the rescue calls of a DownedComponent
## (start_rescue, stop_rescue, the downed getters). Health changes go through this component.
func get_model() -> DamageModelBridge:
	return _model


## One simulation tick of the downed state (#455), driven by the DownedComponent: publishes ENTITY_RESCUED or,
## when it bleeds out, ENTITY_DESTROYED (once, the killer is who put it down). Returns
## DamageModelBridge.tick_downed's Dictionary.
func tick_downed() -> Dictionary:
	var result: Dictionary = _model.tick_downed()
	match result["outcome"]:
		1:
			_lose(result["killer"], &"bled_out", EntityId.INVALID, _downed)
		2:
			if _downed != null:
				_downed.notify_rescued(result["rescuer"])
			_publish(GameEvents.ENTITY_RESCUED, result["rescuer"], {"health": result["health"]})
			if _downed != null:
				_downed.announce_rescued(result["rescuer"])
	return result


## Adds `shield`'s absorption layer (#378) and returns its layer key, or 0 when the entity already holds
## the maximum number of layers (4). ShieldComponent calls this itself; `spec` is DamageModelBridge.add_layer's
## dictionary.
## A non-zero `spec.key` of a layer already added replaces that layer (full again).
func add_shield(shield: Node, spec: Dictionary) -> int:
	var key: int = spec.get("key", 0)
	if not _shields.has(key):
		key = _next_layer
	var full := spec.duplicate()
	full["key"] = key
	if not _model.add_layer(full):
		push_warning("DamageableComponent: %s holds the maximum number of absorption layers; %s is ignored." % [owner, shield])
		return 0
	if key == _next_layer:
		_next_layer += 1
	_shields[key] = shield
	return key


func remove_shield(key: int) -> void:
	_shields.erase(key)
	_model.remove_layer(key)


## Advances one layer by `delta` seconds; publishes SHIELD_RESTORED and returns true when it came back.
func tick_shield(key: int, delta: float) -> bool:
	if not _model.tick_layer(key, delta):
		return false
	_publish(GameEvents.SHIELD_RESTORED, EntityId.INVALID, {"layer": key})
	return true


## One layer as data (current, maximum, fraction, regeneration, broken); empty for an unknown key.
func get_shield(key: int) -> Dictionary:
	return _model.get_layer(key)


## Binds the attribute set (M10-01) layers with attribute keys read their maximum and regeneration from.
func bind_shield_attributes(attributes: AttributeBridge) -> void:
	_model.bind_attributes(attributes, BaseComponent.entity_id_of(owner))


# The destruction of a downed entity: once, credited to who put it down, with that hit's type and kind. `component`
# (the DownedComponent, or null) hears of it.
func _lose(killer: int, cause: StringName, finished_by: int, component: Node) -> void:
	_removed_downed = null
	on_destroyed.emit()
	_publish(GameEvents.ENTITY_DESTROYED, killer, {
		"damage_type": _downed_type, "kind": _downed_kind, "downed": true, "cause": cause, "finished_by": finished_by,
	})
	if component != null:
		component.notify_lost(killer, cause)


# Deferred after a DownedComponent left a downed entity (#478): still down with no DownedComponent opted in, and the
# entity in the tree, the episode has nothing left to tick it, so it is lost now. A component that came back
# (reparenting), a loss in between, or an entity out of the tree as a whole (it ticks again once it is back) keep it.
func _resolve_driverless_downed() -> void:
	if _downed != null or not _model.is_downed() or not is_inside_tree():
		return
	var killer := _model.get_downed_by()
	_model.lose_downed()
	var component: Node = _removed_downed.get_ref() as Node if _removed_downed != null else null
	_lose(killer, &"component_removed", EntityId.INVALID, component)


func _configure_types() -> void:
	_model.set_damage_types(damage_types, armor_class)


func _publish(event_name: StringName, source: int, data: Dictionary) -> void:
	if event_channel == null:
		return
	var subject := BaseComponent.entity_id_of(owner)
	event_channel.emit(GameEvent.create(event_name, subject, source, null, data))
