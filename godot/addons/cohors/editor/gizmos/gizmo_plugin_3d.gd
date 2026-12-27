@tool
extends EditorNode3DGizmoPlugin
## One 3D viewport gizmo kind (#397, CohorsGizmoGeometry.Kind) for Cohors entities: each kind is its own
## plugin, so each gets its own toggle in View > Gizmos. It draws only for the entities the gizmos module
## reports active (an entity, or one of its components, is selected); the shapes come from
## CohorsGizmoGeometry.entity_shapes. Handles edit their value through the module's undo/redo. Godot gives
## handles only to the selected node's gizmo, so for an entity that is active through a selected component
## the handles are drawn as markers and dragged by the module's 3D input path (gizmo_input_3d.gd, #477).

## Height of the ground shapes above the entity's origin, so they do not sink into a flat floor.
const LIFT := 0.05
## Radius of the handle markers drawn for an entity active through a selected component (world units).
const MARKER_RADIUS := 0.25
const MARKER_COLOR := Color(0.2, 0.5, 1.0)

var _kind: CohorsGizmoGeometry.Kind
## The gizmos module: is_active(node), context_for(node) and commit(target, property, value, restore, name).
var _state: Object


func _init(kind: CohorsGizmoGeometry.Kind, state: Object) -> void:
	_kind = kind
	_state = state
	create_material("lines", Color.WHITE, false, true, true)  # vertex colours: add_lines() modulates per shape
	create_handle_material("handles")


func _get_gizmo_name() -> String:
	return CohorsGizmoGeometry.KIND_NAMES[_kind]


# Exported `team` is how a placeholder (non-tool) entity is recognised; entities without the data draw nothing.
func _has_gizmo(node: Node3D) -> bool:
	return &"team" in node and node.has_node(^"Components")


func _redraw(gizmo: EditorNode3DGizmo) -> void:
	gizmo.clear()
	var node := gizmo.get_node_3d()
	if _state == null or not _state.is_active(node):
		return
	var shapes := _shapes(node)
	var to_local := node.global_basis.inverse()
	var yaw := facing_angle(node)
	var material := get_material("lines", gizmo)
	for line: Dictionary in shapes["lines"]:
		var segments: PackedVector2Array = line["segments"]
		if line["facing"]:
			segments = CohorsGizmoGeometry.rotated(segments, yaw)
		gizmo.add_lines(lift(segments, to_local, LIFT), material, false, line["color"])
	var eye: float = shapes["eye"]
	if not is_nan(eye):
		var marker := lift(CohorsGizmoGeometry.to_segments(CohorsGizmoGeometry.circle(0.3, Vector2.ZERO, 16)), to_local, eye)
		marker.append_array([to_local * Vector3.ZERO, to_local * Vector3(0.0, eye, 0.0)])
		gizmo.add_lines(marker, material, false, CohorsGizmoGeometry.VISION_COLOR)
	var handles: Array[Dictionary] = shapes["handles"]
	if handles.is_empty():
		return
	var points := PackedVector2Array()
	for handle in handles:
		points.append(handle["position"])
	if gizmo.is_selected():
		gizmo.add_handles(lift(points, to_local, LIFT), get_material("handles", gizmo), PackedInt32Array())
	else:
		gizmo.add_lines(lift(marker_segments(points), to_local, LIFT), material, false, MARKER_COLOR)


func _get_handle_name(gizmo: EditorNode3DGizmo, handle_id: int, _secondary: bool) -> String:
	var handle := _handle(gizmo, handle_id)
	return handle.get("name", "")


func _get_handle_value(gizmo: EditorNode3DGizmo, handle_id: int, _secondary: bool) -> Variant:
	var handle := _handle(gizmo, handle_id)
	return handle["target"].get(handle["property"]) if not handle.is_empty() else null


func _set_handle(gizmo: EditorNode3DGizmo, handle_id: int, _secondary: bool, camera: Camera3D, screen_pos: Vector2) -> void:
	var handle := _handle(gizmo, handle_id)
	var node := gizmo.get_node_3d()
	if handle.is_empty():
		return
	# The plane the handles are drawn on (LIFT above the entity), so the handle stays under the cursor.
	var offset := CohorsGizmoGeometry.ray_to_plane_offset(node.global_position + Vector3.UP * LIFT,
			camera.project_ray_origin(screen_pos), camera.project_ray_normal(screen_pos))
	if offset.is_finite():
		handle["target"].set(handle["property"], CohorsGizmoGeometry.handle_value(handle, offset))
		node.update_gizmos()


func _commit_handle(gizmo: EditorNode3DGizmo, handle_id: int, _secondary: bool, restore: Variant, cancel: bool) -> void:
	var handle := _handle(gizmo, handle_id)
	if handle.is_empty():
		return
	var target: Object = handle["target"]
	var property: StringName = handle["property"]
	if cancel:
		target.set(property, restore)
	else:
		_state.commit(target, property, target.get(property), restore, "Set " + String(handle["name"]))
	gizmo.get_node_3d().update_gizmos()


## The entity's facing on the ground plane as the angle that turns local forward (-y) onto it: its -Z axis
## projected on (x, z). 0 when it looks straight up or down.
static func facing_angle(node: Node3D) -> float:
	var forward := -node.global_basis.z
	var plane := Vector2(forward.x, forward.z)
	return 0.0 if plane.is_zero_approx() else Vector2(0.0, -1.0).angle_to(plane)


## The handle markers for plane offsets `points`: a small circle and a cross on each, as segments.
static func marker_segments(points: PackedVector2Array) -> PackedVector2Array:
	var segments := PackedVector2Array()
	for point in points:
		segments.append_array(CohorsGizmoGeometry.to_segments(CohorsGizmoGeometry.circle(MARKER_RADIUS, point, 16)))
		segments.append_array([point + Vector2(-MARKER_RADIUS, 0.0), point + Vector2(MARKER_RADIUS, 0.0),
				point + Vector2(0.0, -MARKER_RADIUS), point + Vector2(0.0, MARKER_RADIUS)])
	return segments


## World plane offsets (x, y) at `height` above the entity, as gizmo-local points: `to_local` is the inverse
## of the entity's global basis, so world distances stay true under rotation and scale.
static func lift(points: PackedVector2Array, to_local: Basis, height: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(points.size())
	for i in points.size():
		out[i] = to_local * Vector3(points[i].x, height, points[i].y)
	return out


func _shapes(node: Node3D) -> Dictionary:
	return CohorsGizmoGeometry.entity_shapes(_kind, node, _state.context_for(node))


func _handle(gizmo: EditorNode3DGizmo, handle_id: int) -> Dictionary:
	var handles: Array[Dictionary] = _shapes(gizmo.get_node_3d())["handles"]
	return handles[handle_id] if handle_id >= 0 and handle_id < handles.size() else {}
