@tool
extends RefCounted
## The 3D handle drag while a component is selected (#477). EditorNode3DGizmoPlugin only gives handles to
## the selected node's gizmo, and with an AttackComponent or ProductionComponent selected that node is the
## component, not the entity whose gizmo draws the shapes. So the gizmo draws handle markers for an active
## entity it does not have selected, and the plugin forwards _forward_3d_gui_input here through the gizmos
## module: press near a marker to grab it, move to change the value on the plane the handles are drawn on,
## release to commit one undoable action; right-click or Escape cancels.

const GizmoPlugin3D := preload("res://addons/cohors/editor/gizmos/gizmo_plugin_3d.gd")
## Screen pixels within which a click grabs a handle.
const GRAB_DISTANCE := 10.0

## The gizmos module: active_entities(), context_for(node) and commit(...).
var _state: Object
# The handle being dragged: {"entity", "handle", "restore"}, or empty.
var _drag := {}


func _init(state: Object) -> void:
	_state = state


## Puts the value of an interrupted drag back, with no undo action.
func exit() -> void:
	if not _drag.is_empty():
		_cancel()


## 3D viewport input seen through `camera`. Returns true when the event was used.
func gui_input(camera: Camera3D, event: InputEvent) -> bool:
	if camera == null:
		return false
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT and button.pressed:
			_drag = _grab(camera, button.position)
			return not _drag.is_empty()
		if button.button_index == MOUSE_BUTTON_LEFT and not button.pressed and not _drag.is_empty():
			var handle: Dictionary = _drag["handle"]
			var target: Object = handle["target"]
			var entity: Node3D = _drag["entity"]
			_state.commit(target, handle["property"], target.get(handle["property"]), _drag["restore"], "Set " + String(handle["name"]))
			_drag = {}
			_update(entity)
			return true
		if button.button_index == MOUSE_BUTTON_RIGHT and button.pressed and not _drag.is_empty():
			_cancel()
			return true
	elif event is InputEventMouseMotion and not _drag.is_empty():
		var entity: Node3D = _drag["entity"]
		var handle: Dictionary = _drag["handle"]
		var at := (event as InputEventMouseMotion).position
		var offset := CohorsGizmoGeometry.ray_to_plane_offset(_plane_origin(entity), camera.project_ray_origin(at), camera.project_ray_normal(at))
		if offset.is_finite():
			handle["target"].set(handle["property"], CohorsGizmoGeometry.handle_value(handle, offset))
			_update(entity)
		return true
	elif event is InputEventKey and (event as InputEventKey).keycode == KEY_ESCAPE and event.is_pressed() and not _drag.is_empty():
		_cancel()
		return true
	return false


func is_dragging() -> bool:
	return not _drag.is_empty()


func _grab(camera: Camera3D, screen_position: Vector2) -> Dictionary:
	for entity: Node3D in _entities():
		for kind in CohorsGizmoGeometry.Kind.values():
			for handle: Dictionary in CohorsGizmoGeometry.entity_shapes(kind, entity, _state.context_for(entity))["handles"]:
				var point: Vector2 = handle["position"]
				var world := _plane_origin(entity) + Vector3(point.x, 0.0, point.y)
				if camera.is_position_behind(world):
					continue
				if camera.unproject_position(world).distance_to(screen_position) <= GRAB_DISTANCE:
					return {"entity": entity, "handle": handle, "restore": handle["target"].get(handle["property"])}
	return {}


func _cancel() -> void:
	var handle: Dictionary = _drag["handle"]
	var entity: Node3D = _drag["entity"]
	handle["target"].set(handle["property"], _drag["restore"])
	_drag = {}
	_update(entity)


# The active 3D entities. The handles of a kind hidden under View > Gizmos can still be grabbed: the
# toggle's state is not exposed to scripts.
func _entities() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for node: Node in _state.active_entities():
		if node is Node3D and node.is_inside_tree():
			out.append(node)
	return out


# The plane the handles are drawn on: LIFT above the entity, as the gizmo draws them.
static func _plane_origin(entity: Node3D) -> Vector3:
	return entity.global_position + Vector3.UP * GizmoPlugin3D.LIFT


static func _update(entity: Node3D) -> void:
	if is_instance_valid(entity):
		entity.update_gizmos()
