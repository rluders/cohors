@tool
@icon("res://addons/cohors/icons/formation_layout.svg")
class_name FormationLayout
extends Resource
## FormationLayout (C-11, M3-06): an authorable formation shape. Save it as a .tres, edit it in the
## inspector, and ask it for local slot offsets for any unit count. Slot generation runs in C#
## (dotnet/Formation/FormationSlots.cs); this Resource holds the data and is the GDScript facade.
##
## Offsets are LOCAL: x is right and forward is -y on the movement plane (2D up on screen; -Z in 3D,
## where plane y maps to world z). Nothing here knows world positions; the caller (M3-07) rotates and
## translates the offsets around its own anchor. Spacing is centre-to-centre, in world units (pixels
## in 2D, metres in 3D). Slot order is stable for the same values and count. get_warnings() lists
## impossible values; invalid layouts return no slots and never crash.

enum Kind {
	## One rank, left to right.
	LINE,
	## min(`ranks`, units) rows; units spread evenly, the front ranks take the extra ones; each rank
	## left to right and centred.
	GRID,
	## A chevron: the tip, then a left and a right slot per rank behind it.
	WEDGE,
	## A ring with `spacing` between neighbours; slot 0 at the front, then clockwise.
	CIRCLE,
	## `slot_offsets` are the slots, in their authored order; spacing and ranks are unused.
	CUSTOM,
}

enum Anchor {
	## The slots' centroid along the forward axis is on the origin (a circle's centre).
	CENTER,
	## The front rank is on the origin; the formation extends behind it.
	FRONT,
	## The back rank is on the origin; the formation extends in front of it.
	BACK,
}

const GENERATOR := "res://addons/cohors/dotnet/Formation/FormationSlotGenerator.cs"
## The most slots any layout may produce (FormationSlots.HardSlotLimit in C#).
const HARD_SLOT_LIMIT := 1024

static var _generator: RefCounted

@export var kind: Kind = Kind.LINE:
	set(value):
		kind = value
		emit_changed()
## Centre-to-centre distance between neighbouring slots (> 0).
@export var spacing := 2.0:
	set(value):
		spacing = value
		emit_changed()
## Rows of a GRID (>= 1). The other kinds ignore it.
@export var ranks := 2:
	set(value):
		ranks = value
		emit_changed()
## Rotates the whole layout, clockwise seen from above (Vector2.rotated on the plane).
@export_range(-180.0, 180.0, 0.1, "degrees") var orientation_degrees := 0.0:
	set(value):
		orientation_degrees = value
		emit_changed()
@export var anchor: Anchor = Anchor.CENTER:
	set(value):
		anchor = value
		emit_changed()
## The most slots this layout produces; larger unit counts are clamped (1..HARD_SLOT_LIMIT).
@export var max_slots := 64:
	set(value):
		max_slots = value
		emit_changed()
## Per-slot offsets. Built-in kinds add entry i to slot i after anchoring (a hand nudge); CUSTOM uses
## the entries as the slots themselves.
@export var slot_offsets := PackedVector2Array():
	set(value):
		slot_offsets = value
		emit_changed()


## Local 2D slot offsets for `count` units, in slot order. Empty for an invalid layout or count <= 0.
func get_slots_2d(count: int) -> PackedVector2Array:
	return PackedVector2Array(_get_generator().generate(self, count))


## The same slots on the 3D ground plane: (x, 0, y). Height is always 0.
func get_slots_3d(count: int) -> PackedVector3Array:
	return to_3d(get_slots_2d(count))


## How many slots get_slots_2d(requested) returns: `requested` clamped to max_slots (and, for CUSTOM,
## to the number of offsets).
func get_slot_count(requested: int) -> int:
	return _get_generator().slot_count(self, requested)


## The most slots this layout produces, whatever the requested count.
func get_slot_capacity() -> int:
	return _get_generator().slot_capacity(self)


## Every impossible or contradictory setting, as readable messages; empty when the layout is usable.
func get_warnings() -> PackedStringArray:
	return PackedStringArray(_get_generator().validate(self))


## A gizmo-friendly 2D description for `count` units that needs no scene: `slots`
## (PackedVector2Array), `slot_radius` (half the spacing), `bounds` (Rect2 around the slot circles),
## `facing` (a [from, to] arrow along local forward), and `warnings`. Draw it with draw_circle /
## draw_line, or in an editor gizmo.
func get_preview_2d(count: int) -> Dictionary:
	var description: Dictionary = _get_generator().describe(self, count)
	var slots := PackedVector2Array(description.slots)
	var radius := _preview_radius(slots)
	var bounds := Rect2()
	for i in slots.size():
		var cell := Rect2(slots[i] - Vector2(radius, radius), Vector2(radius, radius) * 2.0)
		bounds = cell if i == 0 else bounds.merge(cell)
	var tip := Vector2(0.0, minf(bounds.position.y, 0.0) - radius * 2.0)
	return {
		"slots": slots,
		"slot_radius": radius,
		"bounds": bounds,
		"facing": PackedVector2Array([Vector2.ZERO, tip]),
		"warnings": PackedStringArray(description.warnings),
	}


## The 3D form of get_preview_2d on the ground plane: `slots` (PackedVector3Array), `slot_radius`,
## `bounds` (a flat AABB), `facing` (PackedVector3Array), and `warnings`.
func get_preview_3d(count: int) -> Dictionary:
	var preview := get_preview_2d(count)
	var bounds: Rect2 = preview.bounds
	return {
		"slots": to_3d(preview.slots),
		"slot_radius": preview.slot_radius,
		"bounds": AABB(Vector3(bounds.position.x, 0.0, bounds.position.y), Vector3(bounds.size.x, 0.0, bounds.size.y)),
		"facing": to_3d(preview.facing),
		"warnings": preview.warnings,
	}


## Plane offsets to 3D ground offsets: (x, y) -> (x, 0, y).
static func to_3d(points: PackedVector2Array) -> PackedVector3Array:
	var result := PackedVector3Array()
	result.resize(points.size())
	for i in points.size():
		result[i] = Vector3(points[i].x, 0.0, points[i].y)
	return result


func _preview_radius(slots: PackedVector2Array) -> float:
	if kind != Kind.CUSTOM and spacing > 0.0:
		return spacing * 0.5
	# CUSTOM: half the closest pair, or 0.5 for a single slot.
	var closest := INF
	for i in slots.size():
		for j in range(i + 1, slots.size()):
			closest = minf(closest, slots[i].distance_to(slots[j]))
	return 0.5 if is_inf(closest) else maxf(closest * 0.5, 0.01)


static func _get_generator() -> RefCounted:
	if _generator == null:
		_generator = load(GENERATOR).new()
	return _generator
