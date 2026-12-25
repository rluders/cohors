@tool
@icon("res://addons/cohors/icons/domain_connector.svg")
class_name DomainConnector
extends Resource
## DomainConnector (M11-01): the only way a path may change movement domain. It joins one position in
## `from_domain` to one position in `to_domain`: a ramp or ladder, a shore access, a landing/take-off
## pad, a portal. Without a connector no route crosses domains. Positions are Vector2 in 2D and Vector3
## in 3D, in each domain's own space. `kind` is a label for tools and debug views; it does not change
## routing. `cost` is the extra path cost of the crossing, in the same unit as path length.

@export var id: StringName = &"":
	set(value):
		id = value
		emit_changed()
@export var kind: StringName = &"portal":
	set(value):
		kind = value
		emit_changed()
@export var from_domain: StringName = &"":
	set(value):
		from_domain = value
		emit_changed()
@export var to_domain: StringName = &"":
	set(value):
		to_domain = value
		emit_changed()
@export var from_position: Variant = Vector3.ZERO:
	set(value):
		from_position = value
		emit_changed()
@export var to_position: Variant = Vector3.ZERO:
	set(value):
		to_position = value
		emit_changed()
@export var cost := 0.0:
	set(value):
		cost = value
		emit_changed()
## When true the connector can also be crossed from `to_domain` back to `from_domain`.
@export var bidirectional := true:
	set(value):
		bidirectional = value
		emit_changed()


static func make(connector_id: StringName, kind_label: StringName, source: StringName, source_position: Variant,
		target: StringName, target_position: Variant, crossing_cost: float = 0.0, two_way: bool = true) -> DomainConnector:
	var connector := DomainConnector.new()
	connector.id = connector_id
	connector.kind = kind_label
	connector.from_domain = source
	connector.from_position = source_position
	connector.to_domain = target
	connector.to_position = target_position
	connector.cost = crossing_cost
	connector.bidirectional = two_way
	return connector


## True when the connector can be crossed from `domain_id` to its other side.
func leaves(domain_id: StringName) -> bool:
	return domain_id == from_domain or (bidirectional and domain_id == to_domain)


## The other domain when leaving `domain_id`.
func other_side(domain_id: StringName) -> StringName:
	return to_domain if domain_id == from_domain else from_domain


## The position in `domain_id` where the connector starts when leaving it.
func entry_position(domain_id: StringName) -> Variant:
	return from_position if domain_id == from_domain else to_position


## The position in the other domain where the connector ends when leaving `domain_id`.
func exit_position(domain_id: StringName) -> Variant:
	return to_position if domain_id == from_domain else from_position


func get_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if id == &"":
		warnings.append("id must not be empty")
	if from_domain == &"" or to_domain == &"":
		warnings.append("from_domain and to_domain must be set")
	elif from_domain == to_domain:
		warnings.append("a connector joins two different domains (both are '%s')" % from_domain)
	if cost < 0.0 or is_nan(cost):
		warnings.append("cost must not be negative (is %s)" % cost)
	if not (from_position is Vector2 or from_position is Vector3) or typeof(from_position) != typeof(to_position):
		warnings.append("from_position and to_position must both be Vector2 (2D) or both Vector3 (3D)")
	return warnings


func is_valid() -> bool:
	return get_warnings().is_empty()
