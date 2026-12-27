@tool
extends EditorPlugin
## Cohors editor plugin. Registers the types listed in plugin_types.gd (M0-07, #394), enters the editor
## modules listed in editor/editor_modules.gd (C-21, M7-01), adds the read-only debug dock (M7-02), and
## hosts the "Cohors" main-screen tab that the modules' pages fill (#410); with no page there is no tab.
## The tab is an EditorDock in DOCK_SLOT_MAIN_SCREEN, Godot 4.8's main-screen API: the deprecated
## _has_main_screen() path wraps get_editor_main_screen() children in a dock it never frees.
## The 2D viewport callbacks and 3D viewport input go to the entered modules (the viewport gizmos, #397).
## Disabling or reloading the plugin undoes all of them. Editor-only: exports exclude the editor folder.
## It also declares the `cohors/debug/console_in_release` project setting (off: release exports have no
## developer console, #403); the setting stays in the project when the plugin is disabled.

const PluginTypes := preload("res://addons/cohors/plugin_types.gd")
const PluginTypeRegistrar := preload("res://addons/cohors/plugin_type_registrar.gd")
const EditorModules := preload("res://addons/cohors/editor/editor_modules.gd")
const DebugDockScript := preload("res://addons/cohors/editor/debug_dock.gd")

var _registrar := PluginTypeRegistrar.new()
var _modules := EditorModuleRegistry.new()
var _dock: Control
var _main_screen: EditorDock


func _enter_tree() -> void:
	_declare_settings()
	_register_types()
	for error in _modules.enter_all(EditorModules.MODULES, self):
		push_error("Cohors: " + error)
	if not _modules.page_ids().is_empty():
		_main_screen = EditorDock.new()
		_main_screen.title = "Cohors"
		_main_screen.layout_key = "Cohors"
		_main_screen.dock_icon = EditorInterface.get_editor_theme().get_icon(&"Node", &"EditorIcons")
		_main_screen.default_slot = EditorDock.DOCK_SLOT_MAIN_SCREEN
		_main_screen.available_layouts = EditorDock.DOCK_LAYOUT_MAIN_SCREEN
		_modules.mount_main_screen(_main_screen)
		add_dock(_main_screen)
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
	if _main_screen:
		remove_dock(_main_screen)
	_modules.exit_all(self)
	if _main_screen:
		_main_screen.free()
		_main_screen = null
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


func _forward_3d_gui_input(camera: Camera3D, event: InputEvent) -> int:
	return AFTER_GUI_INPUT_STOP if _modules.forward_3d_gui_input(camera, event) else AFTER_GUI_INPUT_PASS


func _declare_settings() -> void:
	var setting := DevConsole.SETTING_IN_RELEASE
	if not ProjectSettings.has_setting(setting):
		ProjectSettings.set_setting(setting, false)
	ProjectSettings.set_initial_value(setting, false)
	ProjectSettings.add_property_info({"name": setting, "type": TYPE_BOOL})
	ProjectSettings.set_as_basic(setting, true)
