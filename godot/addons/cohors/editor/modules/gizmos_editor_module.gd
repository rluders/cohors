@tool
extends EditorModule
## Viewport gizmos (#397) for the selected Cohors entities: attack ranges per stance, vision radius and cone
## (and eye height in 3D), the building footprint, exit cell and rally point, formation slots, and the
## projectile blast radius. 3D: one EditorNode3DGizmoPlugin per kind, each with its own View > Gizmos toggle.
## 2D: drawn over the 2D viewport, toggled from the "Cohors Gizmos" toolbar menu. The range and rally handles
## edit `attack_range` and `ProductionComponent.rally_offset` as one undoable action each; in 3D with a
## component selected, through the module's own 3D input path (Godot gives handles only to the selected node). The shapes are
## CohorsGizmoGeometry's plain functions. Editor-only: exports exclude addons/cohors/editor/.
##
## An entity is active while it, or one of its components, is selected. The formation preview uses the
## edited scene's CommandManager.formation, around the first selected unit, for the number of selected units
## (CohorsGizmoGeometry.FORMATION_PREVIEW_UNITS when only one is selected).

const GizmoPlugin3D := preload("res://addons/cohors/editor/gizmos/gizmo_plugin_3d.gd")
const GizmoOverlay2D := preload("res://addons/cohors/editor/gizmos/gizmo_overlay_2d.gd")
const GizmoInput3D := preload("res://addons/cohors/editor/gizmos/gizmo_input_3d.gd")
const DEFAULT_EYE_OFFSET := 1.6

var _plugin: Object
var _gizmos: Array[EditorNode3DGizmoPlugin] = []
var _overlay: RefCounted
var _input_3d: RefCounted
var _active: Array[Node] = []
var _context := {}
var _formation_anchor: Node


func id() -> StringName:
	return &"gizmos"


func enter(plugin: Object) -> void:
	_plugin = plugin
	for kind in CohorsGizmoGeometry.Kind.values():
		var gizmo := GizmoPlugin3D.new(kind, self)
		plugin.add_node_3d_gizmo_plugin(gizmo)
		_gizmos.append(gizmo)
	_overlay = GizmoOverlay2D.new(self)
	_overlay.enter(plugin)
	_input_3d = GizmoInput3D.new(self)
	EditorInterface.get_selection().selection_changed.connect(_refresh)
	var undo_redo: EditorUndoRedoManager = plugin.get_undo_redo()
	undo_redo.history_changed.connect(_refresh)
	undo_redo.version_changed.connect(_refresh)
	_refresh()


func exit(plugin: Object) -> void:
	var selection := EditorInterface.get_selection()
	if selection.selection_changed.is_connected(_refresh):
		selection.selection_changed.disconnect(_refresh)
	var undo_redo: EditorUndoRedoManager = plugin.get_undo_redo()
	if undo_redo.history_changed.is_connected(_refresh):
		undo_redo.history_changed.disconnect(_refresh)
	if undo_redo.version_changed.is_connected(_refresh):
		undo_redo.version_changed.disconnect(_refresh)
	for gizmo in _gizmos:
		plugin.remove_node_3d_gizmo_plugin(gizmo)
	_gizmos.clear()
	if _overlay != null:
		_overlay.exit(plugin)
		_overlay = null
	if _input_3d != null:
		_input_3d.exit()
		_input_3d = null
	_active.clear()
	_context = {}
	_formation_anchor = null
	_plugin = null


## 2D: the plugin edits a Node2D entity or one of its components, so the overlay gets the viewport calls.
## 3D: only a component of a Node3D entity (#477); a selected entity keeps the gizmos' own handles.
func handles(object: Object) -> bool:
	var entity := entity_of(object as Node)
	return entity is Node2D or (entity is Node3D and entity != object)


func forward_canvas_draw_over_viewport(overlay: Control) -> void:
	if _overlay != null:
		_overlay.draw(overlay)


func forward_canvas_gui_input(event: InputEvent) -> bool:
	return _overlay != null and _overlay.gui_input(event)


func forward_3d_gui_input(camera: Camera3D, event: InputEvent) -> bool:
	return _input_3d != null and _input_3d.gui_input(camera, event)


func is_active(node: Node) -> bool:
	return _active.has(node)


func active_entities() -> Array[Node]:
	return _active


## The CohorsGizmoGeometry.entity_shapes context for `node`.
func context_for(node: Node) -> Dictionary:
	var context := _context.duplicate()
	if node != _formation_anchor:
		context["formation_count"] = 0
	return context


## Records the drag of a handle as one undoable action: `value` is the new value, `restore` the one before.
func commit(target: Object, property: StringName, value: Variant, restore: Variant, action_name: String) -> void:
	if value == restore:
		return  # a click or a drag back to the start changes nothing: no undo action, redo history kept
	var undo_redo: Object = _plugin.get_undo_redo() # EditorUndoRedoManager in the editor
	undo_redo.create_action(action_name, UndoRedo.MERGE_DISABLE, target)
	undo_redo.add_do_property(target, property, value)
	undo_redo.add_undo_property(target, property, restore)
	undo_redo.commit_action()


## The entity `node` belongs to: itself when it has a `team` and a `Components` child, else the entity two
## levels up when `node` sits under a `Components` node; null otherwise.
static func entity_of(node: Node) -> Node:
	if node == null:
		return null
	if _is_entity(node):
		return node
	var parent := node.get_parent()
	if parent != null and parent.name == &"Components" and _is_entity(parent.get_parent()):
		return parent.get_parent()
	return null


static func _is_entity(node: Node) -> bool:
	return (node is Node3D or node is Node2D) and &"team" in node and node.has_node(^"Components")


func _refresh() -> void:
	var previous := _active
	_active = []
	for node in EditorInterface.get_selection().get_selected_nodes():
		var entity := entity_of(node)
		if entity != null and not _active.has(entity):
			_active.append(entity)
	_context = _scene_context()
	for node: Node in previous + _active:
		if is_instance_valid(node) and node is Node3D:
			(node as Node3D).update_gizmos()
	if _plugin != null:
		_plugin.update_overlays()


# The scene's default eye offset and formation layout, and the unit the formation preview is drawn around.
func _scene_context() -> Dictionary:
	_formation_anchor = null
	var context := {"eye_offset": DEFAULT_EYE_OFFSET, "formation": null, "formation_count": 0}
	var root := EditorInterface.get_edited_scene_root()
	if _active.is_empty() or root == null:
		return context
	var units := _active.filter(func(node: Node) -> bool: return node is UnitEntity or node is UnitEntity2D)
	var found_vision := false
	var found_formation := false
	for node: Node in [root] + root.find_children("*", "", true, false):
		if not found_vision and is_instance_of(node, load("res://addons/cohors/features/vision/vision_manager.gd")):
			context["eye_offset"] = float(node.get(&"viewer_eye_height"))
			found_vision = true
		elif not found_formation and is_instance_of(node, CommandManager) and node.get(&"formation") is FormationLayout:
			context["formation"] = node.get(&"formation")
			found_formation = true
		if found_vision and found_formation:
			break
	if found_formation and not units.is_empty():
		_formation_anchor = units[0]
		context["formation_count"] = units.size() if units.size() > 1 else CohorsGizmoGeometry.FORMATION_PREVIEW_UNITS
	return context
