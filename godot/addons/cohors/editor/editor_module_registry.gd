@tool
class_name EditorModuleRegistry
extends RefCounted
## Enters and exits EditorModules for the plugin (C-21, M7-01). Entering twice does nothing, so a
## plugin reload cannot duplicate an inspector plugin or dock; exit() undoes exactly what was entered.
## It also owns the Cohors main screen (#410): one page per entered module that returns one, in
## module order, in a TabContainer the plugin puts in its main-screen EditorDock.

const SETTING_PREFIX := "cohors/editor/"
const MAIN_SCREEN_NAME := "CohorsMainScreen"

var _entered: Array[EditorModule] = []
## {module id: the Control its main_screen_page() returned}, in the order the modules were entered.
var _pages := {}
var _main_screen: TabContainer


## Enters every enabled module of `scripts` (res:// paths) that is not already entered. Returns one
## message per script that is not an EditorModule or has an empty or duplicate id.
func enter_all(scripts: Array, plugin: Object) -> PackedStringArray:
	var errors := PackedStringArray()
	for path: String in scripts:
		var script := load(path) as Script if ResourceLoader.exists(path) else null
		var module: Variant = script.new() if script != null and script.can_instantiate() else null
		if not module is EditorModule or (module as EditorModule).id().is_empty():
			errors.append("editor module '%s' is not an EditorModule with an id" % path)
			if module is Node:
				(module as Node).free()
			continue
		errors.append_array(enter_modules([module], plugin))
	return errors


## Enters already-built modules that are enabled and not entered yet. Returns one message per module
## without an id.
func enter_modules(modules: Array, plugin: Object) -> PackedStringArray:
	var errors := PackedStringArray()
	for module: EditorModule in modules:
		if module.id().is_empty():
			errors.append("an editor module has no id")
		elif not is_entered(module.id()) and is_enabled(module.id()):
			module.enter(plugin)
			_entered.append(module)
			var page := module.main_screen_page()
			if page != null:
				_pages[module.id()] = page
				if _main_screen != null:
					_add_tab(module, page)
	return errors


## Exits every entered module, in reverse order, then frees the main screen and every page.
func exit_all(plugin: Object) -> void:
	for index in range(_entered.size() - 1, -1, -1):
		_entered[index].exit(plugin)
	_entered.clear()
	if _main_screen != null:
		if _main_screen.get_parent() != null:
			_main_screen.get_parent().remove_child(_main_screen)
		_main_screen.free()
		_main_screen = null
	# Mounted pages went with the main screen; free the ones that were never mounted.
	for page: Variant in _pages.values():
		if is_instance_valid(page):
			(page as Control).free()
	_pages.clear()


## Adds the pages of the entered modules to a TabContainer under `host` (the plugin's main-screen
## EditorDock, or a fake in tests) and returns it; returns the one already mounted, or null when no
## entered module has a page. exit_all() removes and frees it.
func mount_main_screen(host: Node) -> TabContainer:
	if _main_screen != null or _pages.is_empty():
		return _main_screen
	_main_screen = TabContainer.new()
	_main_screen.name = MAIN_SCREEN_NAME
	_main_screen.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_main_screen.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_main_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for module in _entered:
		if _pages.has(module.id()):
			_add_tab(module, _pages[module.id()])
	host.add_child(_main_screen)
	return _main_screen


## The mounted main screen, or null.
func main_screen() -> TabContainer:
	return _main_screen


## Ids of the entered modules that have a page, in module order.
func page_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for module in _entered:
		if _pages.has(module.id()):
			ids.append(module.id())
	return ids


## True when an entered module handles `object` (EditorPlugin._handles).
func handles(object: Object) -> bool:
	return _entered.any(func(module: EditorModule) -> bool: return module.handles(object))


## Lets every entered module draw over the 2D viewport.
func forward_canvas_draw_over_viewport(overlay: Control) -> void:
	for module in _entered:
		module.forward_canvas_draw_over_viewport(overlay)


## Hands 2D viewport input to the entered modules in order; the first that consumes it wins.
func forward_canvas_gui_input(event: InputEvent) -> bool:
	for module in _entered:
		if module.forward_canvas_gui_input(event):
			return true
	return false


## Hands 3D viewport input to the entered modules in order; the first that consumes it wins.
func forward_3d_gui_input(camera: Camera3D, event: InputEvent) -> bool:
	for module in _entered:
		if module.forward_3d_gui_input(camera, event):
			return true
	return false


func is_entered(module_id: StringName) -> bool:
	return _entered.any(func(module: EditorModule) -> bool: return module.id() == module_id)


func entered_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for module in _entered:
		ids.append(module.id())
	return ids


## Per-project switch: the setting `cohors/editor/<id>`, true when absent.
static func is_enabled(module_id: StringName) -> bool:
	return bool(ProjectSettings.get_setting(SETTING_PREFIX + String(module_id), true))


func _add_tab(module: EditorModule, page: Control) -> void:
	_main_screen.add_child(page)
	var tab := _main_screen.get_tab_idx_from_control(page)
	var title := module.main_screen_title()
	_main_screen.set_tab_title(tab, title if not title.is_empty() else String(module.id()))
	_main_screen.set_tab_icon(tab, module.main_screen_icon())


## Duplicate ids among `scripts`, for the table test.
static func duplicate_ids(scripts: Array) -> PackedStringArray:
	var seen := {}
	var duplicates := PackedStringArray()
	for path: String in scripts:
		var module: EditorModule = (load(path) as Script).new()
		var module_id := String(module.id())
		if seen.has(module_id):
			duplicates.append(module_id)
		seen[module_id] = true
	return duplicates
