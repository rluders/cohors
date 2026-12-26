@tool
extends EditorPlugin
## Cohors editor plugin. Registers the types listed in plugin_types.gd (M0-07, #394), enters the editor
## modules listed in editor/editor_modules.gd (C-21, M7-01), and adds the read-only debug dock (M7-02).
## The 2D viewport callbacks go to the entered modules (the viewport gizmos, #397).
## Disabling or reloading the plugin undoes all of them. Editor-only: exports exclude the editor folder.

const PluginTypes := preload("res://addons/cohors/plugin_types.gd")
const PluginTypeRegistrar := preload("res://addons/cohors/plugin_type_registrar.gd")
const EditorModules := preload("res://addons/cohors/editor/editor_modules.gd")
const DebugDockScript := preload("res://addons/cohors/editor/debug_dock.gd")

var _registrar := PluginTypeRegistrar.new()
var _modules := EditorModuleRegistry.new()
var _dock: Control


func _enter_tree() -> void:
	_register_types()
	for error in _modules.enter_all(EditorModules.MODULES, self):
		push_error("Cohors: " + error)
	_dock = DebugDockScript.new()
	_dock.root_provider = func() -> Node: return EditorInterface.get_edited_scene_root()
	add_control_to_dock(DOCK_SLOT_RIGHT_BL, _dock)


## Registers the table once every row's class is in the global class cache. On a project's first start the
## plugin enters before the editor has scanned the addon's scripts and C# classes, and loading a row's
## script then fails to parse, so it waits for script_classes_updated.
func _register_types() -> void:
	var filesystem := EditorInterface.get_resource_filesystem()
	var waiting := filesystem.script_classes_updated.is_connected(_register_types)
	if not PluginTypeRegistrar.missing_classes(PluginTypes.TYPES).is_empty():
		if not waiting:
			filesystem.script_classes_updated.connect(_register_types)
		return
	if waiting:
		filesystem.script_classes_updated.disconnect(_register_types)
	for error in _registrar.register_all(PluginTypes.TYPES, add_custom_type):
		push_error("Cohors: " + error)


func _exit_tree() -> void:
	var filesystem := EditorInterface.get_resource_filesystem()
	if filesystem.script_classes_updated.is_connected(_register_types):
		filesystem.script_classes_updated.disconnect(_register_types)
	_modules.exit_all(self)
	_registrar.unregister_all(remove_custom_type)
	if _dock:
		remove_control_from_docks(_dock)
		_dock.free()
		_dock = null


func _handles(object: Object) -> bool:
	return _modules.handles(object)


func _forward_canvas_draw_over_viewport(overlay: Control) -> void:
	_modules.forward_canvas_draw_over_viewport(overlay)


func _forward_canvas_gui_input(event: InputEvent) -> bool:
	return _modules.forward_canvas_gui_input(event)
