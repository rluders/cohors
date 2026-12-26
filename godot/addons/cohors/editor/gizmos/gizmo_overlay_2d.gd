@tool
extends RefCounted
## The 2D viewport gizmos (#397): the same CohorsGizmoGeometry shapes as the 3D gizmos, drawn over the 2D
## editor viewport for the active Node2D entities, with draggable handles. The 2D editor has no View > Gizmos
## menu, so a "Cohors Gizmos" menu in its toolbar holds one check item per kind; the choice is saved in the
## project's editor metadata. The plugin forwards _forward_canvas_draw_over_viewport and
## _forward_canvas_gui_input here through the gizmos module.

const METADATA_SECTION := "cohors_gizmos_2d"
## Screen pixels within which a click grabs a handle.
const GRAB_DISTANCE := 10.0
const LINE_WIDTH := 2.0
const HANDLE_RADIUS := 6.0

## The gizmos module: active_entities(), context_for(node) and commit(...).
var _state: Object
var _plugin: Object
var _menu: MenuButton
# The handle being dragged: {"entity", "handle", "restore"}, or empty.
var _drag := {}


func _init(state: Object) -> void:
	_state = state


func enter(plugin: Object) -> void:
	_plugin = plugin
	_menu = MenuButton.new()
	_menu.text = "Cohors Gizmos"
	_menu.flat = true
	var popup := _menu.get_popup()
	popup.hide_on_checkable_item_selection = false
	for kind in CohorsGizmoGeometry.Kind.values():
		popup.add_check_item(CohorsGizmoGeometry.KIND_NAMES[kind], kind)
		popup.set_item_checked(popup.get_item_index(kind), is_shown(kind))
	popup.id_pressed.connect(_on_menu_id)
	plugin.add_control_to_container(EditorPlugin.CONTAINER_CANVAS_EDITOR_MENU, _menu)


func exit(plugin: Object) -> void:
	if not _drag.is_empty():
		_cancel()  # an interrupted drag leaves the value as it was, with no undo action
	_drag = {}
	if _menu != null:
		plugin.remove_control_from_container(EditorPlugin.CONTAINER_CANVAS_EDITOR_MENU, _menu)
		_menu.queue_free()
		_menu = null
	_plugin = null


## Whether gizmo `kind` is on in 2D (default on).
func is_shown(kind: CohorsGizmoGeometry.Kind) -> bool:
	var settings := EditorInterface.get_editor_settings()
	return bool(settings.get_project_metadata(METADATA_SECTION, String(CohorsGizmoGeometry.KIND_IDS[kind]), true))


func draw(overlay: Control) -> void:
	var view := _canvas_transform()
	for entity: Node2D in _entities():
		for kind in CohorsGizmoGeometry.Kind.values():
			if not is_shown(kind):
				continue
			var shapes := CohorsGizmoGeometry.entity_shapes(kind, entity, _state.context_for(entity))
			for line: Dictionary in shapes["lines"]:
				var segments := _to_screen(entity, line["segments"], line["facing"], view)
				if segments.size() >= 2:
					overlay.draw_multiline(segments, line["color"], LINE_WIDTH)
			for handle: Dictionary in shapes["handles"]:
				var at: Vector2 = view * (entity.global_position + handle["position"])
				overlay.draw_circle(at, HANDLE_RADIUS, Color.WHITE)
				overlay.draw_circle(at, HANDLE_RADIUS - 2.0, Color(0.2, 0.5, 1.0))


## Drags a handle: press near one to grab it, move to change the value, release to commit one undoable
## action; right-click or Escape cancels. Returns true when the event was used.
func gui_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT and button.pressed:
			_drag = _grab(button.position)
			return not _drag.is_empty()
		if button.button_index == MOUSE_BUTTON_LEFT and not button.pressed and not _drag.is_empty():
			var handle: Dictionary = _drag["handle"]
			var target: Object = handle["target"]
			_state.commit(target, handle["property"], target.get(handle["property"]), _drag["restore"], "Set " + String(handle["name"]))
			_drag = {}
			return true
		if button.button_index == MOUSE_BUTTON_RIGHT and button.pressed and not _drag.is_empty():
			_cancel()
			return true
	elif event is InputEventMouseMotion and not _drag.is_empty():
		var entity: Node2D = _drag["entity"]
		var handle: Dictionary = _drag["handle"]
		var offset := _canvas_transform().affine_inverse() * (event as InputEventMouseMotion).position - entity.global_position
		handle["target"].set(handle["property"], CohorsGizmoGeometry.handle_value(handle, offset))
		_update()
		return true
	elif event is InputEventKey and (event as InputEventKey).keycode == KEY_ESCAPE and event.is_pressed() and not _drag.is_empty():
		_cancel()
		return true
	return false


func _grab(screen_position: Vector2) -> Dictionary:
	var view := _canvas_transform()
	for entity: Node2D in _entities():
		for kind in CohorsGizmoGeometry.Kind.values():
			if not is_shown(kind):
				continue
			for handle: Dictionary in CohorsGizmoGeometry.entity_shapes(kind, entity, _state.context_for(entity))["handles"]:
				if (view * (entity.global_position + handle["position"])).distance_to(screen_position) <= GRAB_DISTANCE:
					return {"entity": entity, "handle": handle, "restore": handle["target"].get(handle["property"])}
	return {}


func _cancel() -> void:
	var handle: Dictionary = _drag["handle"]
	handle["target"].set(handle["property"], _drag["restore"])
	_drag = {}
	_update()


func _entities() -> Array[Node2D]:
	var out: Array[Node2D] = []
	for node: Node in _state.active_entities():
		if node is Node2D and node.is_inside_tree():
			out.append(node)
	return out


func _to_screen(entity: Node2D, segments: PackedVector2Array, facing: bool, view: Transform2D) -> PackedVector2Array:
	var points := CohorsGizmoGeometry.rotated(segments, entity.global_rotation) if facing else segments
	var out := PackedVector2Array()
	out.resize(points.size())
	for i in points.size():
		out[i] = view * (entity.global_position + points[i])
	return out


static func _canvas_transform() -> Transform2D:
	return EditorInterface.get_editor_viewport_2d().global_canvas_transform


func _on_menu_id(kind: int) -> void:
	var popup := _menu.get_popup()
	var index := popup.get_item_index(kind)
	var shown := not popup.is_item_checked(index)
	popup.set_item_checked(index, shown)
	EditorInterface.get_editor_settings().set_project_metadata(METADATA_SECTION, String(CohorsGizmoGeometry.KIND_IDS[kind]), shown)
	_update()


func _update() -> void:
	if _plugin != null:
		_plugin.update_overlays()
