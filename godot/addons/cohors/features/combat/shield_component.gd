@tool
@icon("res://addons/cohors/icons/shield.svg")
extends BaseComponent
class_name ShieldComponent
## One absorption layer (#378) on a node entity: an energy shield, plating or a barrier that takes hits
## before health. It adds its layer to the entity's DamageableComponent, which owns every rule (in the C#
## DamageModel): order, armor class, overflow, the regeneration delay and the events. This node only holds the
## authored values, ticks its layer and hands presentation data out: `get_fraction()` and the `hit`,
## `broken` and `restored` signals. How the shield looks belongs to the game.

## This layer absorbed part of a hit (`absorbed` may be 0 when the layer's armor class is immune). For
## impact effects such as a ripple.
signal hit(absorbed: int, source: int)
## The hit from `source` took the layer to zero (once until it is restored).
signal broken(source: int)
## The broken layer regenerated above zero.
signal restored()

## The layer's value; it starts full.
@export_range(0, 100, 1, "or_greater") var max_shield: int = 50
## Value regained per second once `regeneration_delay` seconds passed without a hit (0 = never).
@export_range(0.0, 100.0, 0.1, "or_greater") var regeneration_per_second: float = 0.0
## Seconds without a hit on the entity before the layer regenerates.
@export_range(0.0, 60.0, 0.1, "or_greater") var regeneration_delay: float = 0.0
## The armor class this layer resolves hits against: a name in the DamageableComponent's `damage_types`.
## Empty: the layer takes raw damage. The rest of a hit that breaks the layer resolves against the entity's armor.
@export var armor_class: StringName = &""
## When true, the hit that breaks this layer ends there: nothing reaches the next layer or health.
@export var stops_overflow := false
## Lower orders are hit first (equal orders: the layer added first).
@export var order := 0
## Tick the layer in _physics_process. Turn it off to drive tick() yourself (replays, a fixed-tick world).
@export var auto_step := true

## The DamageableComponent this layer protects; null finds the entity's own (BaseComponent.find_on).
var damageable: DamageableComponent

var _key := 0
var _attributes: AttributeBridge
var _max_attribute := -1
var _regeneration_attribute := -1


func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	if damageable == null:
		damageable = BaseComponent.find_on(owner, DamageableComponent) as DamageableComponent
	if damageable == null:
		push_error("ShieldComponent: %s has no DamageableComponent." % owner)
		return
	if not damageable.is_node_ready():
		await damageable.ready
	_register()


## The scene tree warnings (#398): the layer is added to the entity's DamageableComponent.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := super()
	NodeWarnings.add(warnings, NodeWarnings.missing_component(owner, DamageableComponent, "the shield has no health to protect and absorbs nothing"))
	return warnings


## Quick fix (#398): add the missing DamageableComponent.
func get_configuration_fixes() -> Array[Dictionary]:
	var fixes := super()
	NodeWarnings.add_fix(fixes, NodeWarnings.add_component_fix(owner, DamageableComponent))
	return fixes


func _enter_tree() -> void:
	if is_node_ready() and _key == 0 and is_instance_valid(damageable) and damageable.is_node_ready():
		_register()


func _exit_tree() -> void:
	if _key != 0 and is_instance_valid(damageable):
		damageable.remove_shield(_key)
	_key = 0


func _physics_process(delta: float) -> void:
	if auto_step and not Engine.is_editor_hint():
		tick(delta)


## One shield step: advances the regeneration delay and the regeneration by `delta` seconds. Runs in
## _physics_process while `auto_step` is on; turn `auto_step` off and call it from your own fixed tick instead.
func tick(delta: float) -> void:
	if _key != 0 and damageable.tick_shield(_key, delta):
		restored.emit()


## Lets buffs and upgrades (M10-01) change this layer: `max_key` and `regeneration_key` are attribute keys of
## `attributes` ("" keeps that value on the exports, which are the base the modifiers apply over). The layer
## is added again, full. Returns "" or an error.
func bind_attributes(attributes: AttributeBridge, max_key := "", regeneration_key := "") -> String:
	_attributes = attributes
	_max_attribute = -1
	_regeneration_attribute = -1
	if attributes != null:
		if not attributes.is_configured():
			return "NotConfigured"
		_max_attribute = attributes.get_attribute_id(max_key) if max_key != "" else -1
		_regeneration_attribute = attributes.get_attribute_id(regeneration_key) if regeneration_key != "" else -1
		if (max_key != "" and _max_attribute < 0) or (regeneration_key != "" and _regeneration_attribute < 0):
			return "UnknownAttribute"
	if _key != 0:
		_register()
	return ""


## The layer key in the DamageableComponent's events (payload.layer); 0 before the layer is added.
func get_layer_key() -> int:
	return _key


func get_current() -> int:
	return _state().get("current", 0)


func get_maximum() -> int:
	return _state().get("maximum", 0)


## Current / maximum (0..1): what a shield effect reads.
func get_fraction() -> float:
	return _state().get("fraction", 0.0)


func is_broken() -> bool:
	return _state().get("broken", false)


## Called by the DamageableComponent for every hit that reached this layer.
func notify_hit(absorbed: int, source: int, was_broken: bool) -> void:
	hit.emit(absorbed, source)
	if was_broken:
		broken.emit(source)


func _state() -> Dictionary:
	return damageable.get_shield(_key) if _key != 0 else {}


func _register() -> void:
	if _attributes != null:
		damageable.bind_shield_attributes(_attributes)
	_key = damageable.add_shield(self, {
		"key": _key,
		"maximum": max_shield,
		"regeneration": regeneration_per_second,
		"delay": regeneration_delay,
		"armor_class": String(armor_class),
		"stops_overflow": stops_overflow,
		"order": order,
		"maximum_attribute": _max_attribute,
		"regeneration_attribute": _regeneration_attribute,
	})
