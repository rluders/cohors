@tool
class_name EditorModuleRegistry
extends RefCounted
## Enters and exits EditorModules for the plugin (C-21, M7-01). Entering twice does nothing, so a
## plugin reload cannot duplicate an inspector plugin or dock; exit() undoes exactly what was entered.

const SETTING_PREFIX := "cohors/editor/"

var _entered: Array[EditorModule] = []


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
	return errors


## Exits every entered module, in reverse order.
func exit_all(plugin: Object) -> void:
	for index in range(_entered.size() - 1, -1, -1):
		_entered[index].exit(plugin)
	_entered.clear()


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
