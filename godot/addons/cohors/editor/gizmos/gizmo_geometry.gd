@tool
class_name CohorsGizmoGeometry
extends RefCounted
## What the editor viewport gizmos (#397) draw, as plain functions: authored values in, shapes on the
## ground plane out. No editor, no scene, no viewport, so the 2D overlay, the 3D gizmos and the tests share
## one source. The 3D gizmos lift plane points (x, y) to (x, 0, y); the 2D overlay draws them as they are.
##
## Coordinates are offsets from the entity on the ground plane. Distances (ranges, radii, the footprint, the
## rally offset) are world units along world axes, as the runtime measures them. Facing-relative shapes (the
## formation slots, the blast preview) use the FormationLayout convention: x right, forward is -y; the
## callers turn them by the entity's facing.

# Loaded at run time, never named: these scripts name C# bridge types, and a clean install imports the
# editor before the C# assembly is built (#370).
const ATTACK_COMPONENT_PATH := "res://addons/cohors/features/combat/attack_component.gd"
const PRODUCTION_COMPONENT_PATH := "res://addons/cohors/features/construction/production_component.gd"

## The gizmo kinds: one View > Gizmos toggle each in 3D, one check item each in the 2D menu.
enum Kind { ATTACK, VISION, BUILDING, FORMATION, BLAST }

## Stable ids, indexed by Kind (the 2D toggles are saved under them).
const KIND_IDS: Array[StringName] = [&"attack_ranges", &"vision", &"building", &"formation", &"blast"]
## Menu labels, indexed by Kind.
const KIND_NAMES: Array[String] = [
	"Cohors Attack Ranges", "Cohors Vision", "Cohors Building Footprint", "Cohors Formation Slots", "Cohors Blast Radius",
]
## Segments of a full circle.
const CIRCLE_SEGMENTS := 64
## Units the formation preview places when no other count is given.
const FORMATION_PREVIEW_UNITS := 9
## The most footprint grid lines drawn per axis, so a huge footprint with tiny cells stays cheap.
const MAX_GRID_LINES := 128
## The handle drags of ranges and the rally offset snap to this step (world units).
const HANDLE_SNAP := 0.1

## Ring colours per stance (UnitStances.Stance): the weapon range is drawn opaque, the scan and chase rings fainter.
const STANCE_COLORS := {
	UnitStances.Stance.AGGRESSIVE: Color(1.0, 0.3, 0.2),
	UnitStances.Stance.DEFENSIVE: Color(1.0, 0.75, 0.2),
	UnitStances.Stance.HOLD: Color(0.3, 0.6, 1.0),
	UnitStances.Stance.PASSIVE: Color(0.75, 0.75, 0.75),
}
const VISION_COLOR := Color(1.0, 0.9, 0.2)
const FOOTPRINT_COLOR := Color(0.3, 0.9, 1.0)
const EXIT_COLOR := Color(0.3, 1.0, 0.4)
const RALLY_COLOR := Color(1.0, 0.5, 1.0)
const FORMATION_COLOR := Color(0.6, 1.0, 0.6)
const BLAST_COLOR := Color(1.0, 0.45, 0.1)


## A closed circle polyline of `radius` around `center` (first point repeated last); empty for radius <= 0
## or a non-finite radius.
static func circle(radius: float, center := Vector2.ZERO, segments := CIRCLE_SEGMENTS) -> PackedVector2Array:
	var points := PackedVector2Array()
	if not (radius > 0.0) or not is_finite(radius):
		return points
	var steps := maxi(segments, 3)
	for i in steps + 1:
		points.append(center + Vector2.from_angle(TAU * i / steps) * radius)
	return points


## A closed axis-aligned rectangle polyline of full `size` centred on `center`; empty for a zero size.
static func rectangle(size: Vector2, center := Vector2.ZERO) -> PackedVector2Array:
	var half := size.abs() * 0.5
	if half.x <= 0.0 or half.y <= 0.0:
		return PackedVector2Array()
	return PackedVector2Array([
		center + Vector2(-half.x, -half.y), center + Vector2(half.x, -half.y),
		center + Vector2(half.x, half.y), center + Vector2(-half.x, half.y), center + Vector2(-half.x, -half.y),
	])


## A polyline as line segments (point pairs), the form EditorNode3DGizmo.add_lines and draw_multiline take.
static func to_segments(polyline: PackedVector2Array) -> PackedVector2Array:
	var segments := PackedVector2Array()
	for i in range(1, polyline.size()):
		segments.append(polyline[i - 1])
		segments.append(polyline[i])
	return segments


## `points` turned by `angle` radians (Vector2.rotated), e.g. local forward to the entity's facing.
static func rotated(points: PackedVector2Array, angle: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(points.size())
	for i in points.size():
		out[i] = points[i].rotated(angle)
	return out


## The values of an AttackComponent (or any object with the same properties) the attack gizmo reads.
static func attack_values(attack: Object) -> Dictionary:
	return {
		"attack_range": _float(attack, &"attack_range"),
		"stance": int(_value(attack, &"stance", UnitStances.Stance.PASSIVE)),
		"acquisition_radius": _float(attack, &"acquisition_radius"),
		"leash": _float(attack, &"leash"),
		"defensive_leash": _float(attack, &"defensive_leash"),
	}


## The attack gizmo's rings for the values of attack_values(): an Array of {"name", "radius", "color"}, the
## weapon range first. The rules are TargetAcquisition's (#339): an aggressive unit scans
## `acquisition_radius` (0: the weapon range) and chases within `leash` + range of its anchor; a defensive
## unit scans its weapon range and chases within `defensive_leash` + range; hold and passive units only have
## the weapon range. A ring that equals the weapon range, or a leash of 0, is not drawn.
static func attack_rings(values: Dictionary) -> Array[Dictionary]:
	var attack_range: float = maxf(values.get("attack_range", 0.0), 0.0)
	var stance: int = values.get("stance", UnitStances.Stance.PASSIVE)
	var color: Color = STANCE_COLORS.get(stance, STANCE_COLORS[UnitStances.Stance.PASSIVE])
	var rings: Array[Dictionary] = [{"name": &"attack_range", "radius": attack_range, "color": color}]
	var faint := Color(color, 0.6)
	var fainter := Color(color, 0.35)
	match stance:
		UnitStances.Stance.AGGRESSIVE:
			var acquisition: float = values.get("acquisition_radius", 0.0)
			var scan := acquisition if acquisition > 0.0 else attack_range
			if not is_equal_approx(scan, attack_range):
				rings.append({"name": &"acquisition_radius", "radius": scan, "color": faint})
			var leash: float = values.get("leash", 0.0)
			if leash > 0.0:
				rings.append({"name": &"leash", "radius": leash + attack_range, "color": fainter})
		UnitStances.Stance.DEFENSIVE:
			var defensive: float = values.get("defensive_leash", 0.0)
			if defensive > 0.0:
				rings.append({"name": &"defensive_leash", "radius": defensive + attack_range, "color": fainter})
	return rings


## Where the range handle sits for `attack_range`: on the +x side of the ring.
static func range_handle(attack_range: float) -> Vector2:
	return Vector2(maxf(attack_range, 0.0), 0.0)


## The range a handle dragged to plane offset `point` sets: its distance from the entity, snapped to
## HANDLE_SNAP, never negative.
static func range_from_handle(point: Vector2) -> float:
	if not point.is_finite():
		return 0.0
	return maxf(snappedf(point.length(), HANDLE_SNAP), 0.0)


## A viewer's sight outline: the circle of `radius`, or with a `facing` (a plane direction) and a full
## `cone_angle` between 0 and TAU, the cone the vision backend uses (centre first and last). The same outline
## as the runtime vision overlay (VisionOverlayModel.cone_outline).
static func vision_outline(radius: float, facing: Vector2, cone_angle: float) -> PackedVector2Array:
	if not (radius > 0.0):
		return PackedVector2Array()
	return VisionOverlayModel.new().cone_outline(
		{"position": Vector2.ZERO, "radius": radius, "facing": facing, "cone_angle": cone_angle}, true)


## The values of an entity the vision gizmo reads: `radius` (`sight_range`), `facing` and `cone_angle` (the
## optional `vision_facing` and `vision_cone_angle`), and `eye_offset`: the entity's `vision_eye_offset`, else
## `default_eye_offset` (the scene's VisionManager.viewer_eye_height).
static func vision_values(entity: Object, default_eye_offset: float) -> Dictionary:
	var facing: Variant = _value(entity, &"vision_facing", Vector2.ZERO)
	return {
		"radius": _float(entity, &"sight_range"),
		"facing": facing if facing is Vector2 else Vector2.ZERO,
		"cone_angle": _float(entity, &"vision_cone_angle"),
		"eye_offset": float(_value(entity, &"vision_eye_offset", default_eye_offset)),
	}


## The footprint of a building: {"outline": the rectangle polyline of full `size`, "grid": segments of the
## `cell`-sized grid inside it, from its -x/-y corner}. Empty arrays for a zero size; no grid for cell <= 0.
static func footprint(size: Vector2, cell: float) -> Dictionary:
	var outline := rectangle(size)
	var grid := PackedVector2Array()
	if not outline.is_empty() and cell > 0.0:
		var half := size.abs() * 0.5
		var columns := mini(ceili(2.0 * half.x / cell - 0.0001), MAX_GRID_LINES)
		var rows := mini(ceili(2.0 * half.y / cell - 0.0001), MAX_GRID_LINES)
		for i in range(1, columns):
			var x := -half.x + cell * i
			grid.append_array([Vector2(x, -half.y), Vector2(x, half.y)])
		for j in range(1, rows):
			var y := -half.y + cell * j
			grid.append_array([Vector2(-half.x, y), Vector2(half.x, y)])
	return {"outline": outline, "grid": grid}


## The exit cell ProductionComponent picks when nothing blocks it: the first cell of the first ring around
## `size`, nearest `rally_offset` (or the +y front without one). {"center": Vector2, "outline": the cell
## square}; empty for cell <= 0.
static func exit_cell(size: Vector2, cell: float, rings: int, rally_offset: Vector2) -> Dictionary:
	if not (cell > 0.0):
		return {}
	var toward: Vector2 = rally_offset if rally_offset != Vector2.ZERO else load(PRODUCTION_COMPONENT_PATH).exit_front(Vector2.ZERO, size, cell, maxi(rings, 1))
	var candidates: PackedVector2Array = load(PRODUCTION_COMPONENT_PATH).exit_candidates(Vector2.ZERO, size, 1, cell, toward)
	if candidates.is_empty():
		return {}
	return {"center": candidates[0], "outline": rectangle(Vector2(cell, cell), candidates[0])}


## The rally offset a handle dragged to plane offset `point` sets, snapped to HANDLE_SNAP.
static func rally_from_handle(point: Vector2) -> Vector2:
	if not point.is_finite():
		return Vector2.ZERO
	return point.snappedf(HANDLE_SNAP)


## The formation preview of `layout` for `count` units: {"slots": PackedVector2Array of local slot centres,
## "circles": one closed polyline per slot, "facing": the [from, to] forward arrow, "warnings"}. Empty for no
## layout. Slot generation is FormationLayout.get_preview_2d (the C# generator).
static func formation(layout: FormationLayout, count: int) -> Dictionary:
	if layout == null:
		return {}
	var preview := layout.get_preview_2d(count)
	var circles: Array[PackedVector2Array] = []
	var slots: PackedVector2Array = preview.get("slots", PackedVector2Array())
	var radius: float = preview.get("slot_radius", 0.0)
	for slot in slots:
		circles.append(circle(radius * 0.8, slot, 16))
	return {"slots": slots, "circles": circles, "facing": preview.get("facing", PackedVector2Array()), "warnings": preview.get("warnings", PackedStringArray())}


## The blast preview of a projectile weapon: the ProjectileData `blast_radius` circle centred where a shot at
## full `attack_range` lands, straight ahead (local -y). {"center", "radius", "outline"}; empty without a
## projectile or a blast.
static func blast(attack_range: float, projectile: Object) -> Dictionary:
	var radius := _float(projectile, &"blast_radius")
	if not (radius > 0.0):
		return {}
	var center := Vector2(0.0, -maxf(attack_range, 0.0))
	return {"center": center, "radius": radius, "outline": circle(radius, center)}


## Everything gizmo `kind` draws for `entity` (a 2D or 3D entity node with a `Components` child), read from
## its exported values only, so it works on the placeholder instances the editor gives non-tool scripts:
##
## - `lines`: Array of {"segments": PackedVector2Array point pairs, "color", "facing": bool}. `facing` shapes
##   are in the entity's local frame (forward -y) and must be turned by its facing; the others are world offsets.
## - `handles`: Array of {"name", "position" (world plane offset), "target" (the object to edit),
##   "property", "mode"}: mode &"range" sets range_from_handle(), &"point" sets rally_from_handle().
## - `eye`: the eye height above the entity (vision, 3D only), or NAN.
##
## `context`: "eye_offset" (default eye offset, the scene's VisionManager.viewer_eye_height), "formation" (the
## scene's FormationLayout) and "formation_count" (units to preview; 0 draws no formation).
static func entity_shapes(kind: Kind, entity: Node, context: Dictionary = {}) -> Dictionary:
	var lines: Array[Dictionary] = []
	var handles: Array[Dictionary] = []
	var eye := NAN
	var attack := BaseComponent.find_on(entity, load(ATTACK_COMPONENT_PATH))
	match kind:
		Kind.ATTACK:
			if attack != null:
				for ring in attack_rings(attack_values(attack)):
					_add(lines, circle(ring["radius"]), ring["color"])
				handles.append({"name": "Attack Range", "position": range_handle(attack.get(&"attack_range")),
						"target": attack, "property": &"attack_range", "mode": &"range"})
		Kind.VISION:
			if entity != null and &"sight_range" in entity:
				var vision := vision_values(entity, float(context.get("eye_offset", 1.6)))
				_add(lines, vision_outline(vision["radius"], vision["facing"], vision["cone_angle"]), VISION_COLOR)
				eye = vision["eye_offset"]
		Kind.BUILDING:
			var production := BaseComponent.find_on(entity, load(PRODUCTION_COMPONENT_PATH))
			var size: Variant = _value(production, &"footprint_size", null) if production != null else _value(entity, &"target_size", null)
			var cell := _float(production, &"exit_cell_size") if production != null else 1.0
			if size is Vector2:
				var shape := footprint(size, cell)
				_add(lines, shape["outline"], FOOTPRINT_COLOR)
				lines.append({"segments": shape["grid"], "color": Color(FOOTPRINT_COLOR, 0.4), "facing": false})
			if production != null and size is Vector2:
				var rally: Variant = _value(production, &"rally_offset", Vector2.ZERO)
				rally = rally if rally is Vector2 and rally.is_finite() else Vector2.ZERO
				var exit := exit_cell(size, cell, int(_value(production, &"exit_search_rings", 1)), rally)
				if not exit.is_empty():
					_add(lines, exit["outline"], EXIT_COLOR)
				if rally != Vector2.ZERO:
					lines.append({"segments": PackedVector2Array([Vector2.ZERO, rally]), "color": RALLY_COLOR, "facing": false})
					_add(lines, circle(maxf(cell, 0.1) * 0.35, rally, 12), RALLY_COLOR)
				var at: Vector2 = rally if rally != Vector2.ZERO else exit.get("center", Vector2.ZERO)
				handles.append({"name": "Rally Point", "position": at, "target": production, "property": &"rally_offset", "mode": &"point"})
		Kind.FORMATION:
			var count := int(context.get("formation_count", 0))
			var preview := formation(context.get("formation") as FormationLayout, count) if count > 0 else {}
			for slot_circle: PackedVector2Array in preview.get("circles", []):
				_add(lines, slot_circle, FORMATION_COLOR, true)
			var arrow: PackedVector2Array = preview.get("facing", PackedVector2Array())
			if arrow.size() == 2:
				lines.append({"segments": arrow, "color": FORMATION_COLOR, "facing": true})
		Kind.BLAST:
			if attack != null:
				var shape := blast(_float(attack, &"attack_range"), _value(attack, &"projectile", null))
				if not shape.is_empty():
					_add(lines, shape["outline"], BLAST_COLOR, true)
	return {"lines": lines, "handles": handles, "eye": eye}


## The plane offset of the point a ray hits on the horizontal plane through `origin_3d` (the 3D handle drag),
## or Vector2.INF when the ray is parallel to it or points away.
static func ray_to_plane_offset(origin_3d: Vector3, ray_origin: Vector3, ray_direction: Vector3) -> Vector2:
	var hit: Variant = Plane(Vector3.UP, origin_3d.y).intersects_ray(ray_origin, ray_direction)
	if hit == null:
		return Vector2.INF
	return Vector2(hit.x - origin_3d.x, hit.z - origin_3d.z)


## The value a handle of entity_shapes() sets when dragged to world plane offset `point`.
static func handle_value(handle: Dictionary, point: Vector2) -> Variant:
	return range_from_handle(point) if handle.get("mode") == &"range" else rally_from_handle(point)


static func _add(lines: Array[Dictionary], polyline: PackedVector2Array, color: Color, facing := false) -> void:
	if polyline.size() >= 2:
		lines.append({"segments": to_segments(polyline), "color": color, "facing": facing})


static func _value(source: Object, property: StringName, fallback: Variant) -> Variant:
	if source == null:
		return fallback
	var value: Variant = source.get(property)
	return fallback if value == null else value


static func _float(source: Object, property: StringName) -> float:
	var value: Variant = _value(source, property, 0.0)
	return float(value) if value is float or value is int else 0.0
