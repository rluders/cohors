@tool
class_name CohorsProjectSetup
extends RefCounted
## What "Project > Tools > Cohors: Set up project..." changes (#395), as a plan before it changes it.
## plan() lists every item with its current value and a status; apply() makes only the ADD items and
## never overwrites or removes anything: an InputMap action that already exists is kept whatever its
## keys, a setting the user changed from the engine default is kept, and an existing folder or
## template file is left alone. So a second run plans no change. The dialog and validate_project.gd
## both read this plan.
##
## Settings are read and written through `store` (ProjectSettings by default; tests pass a fake) and
## files under `root` (res:// by default). apply() does not save project.godot: the caller does, with
## store.save().

enum Kind { INPUT, SETTING, FOLDER, TEMPLATE, DOTNET }
## ADD: apply() would make it. OK: already as recommended. KEEP: a user value that differs is kept.
## MANUAL: needs a step in the editor; apply() cannot do it.
enum Status { ADD, OK, KEEP, MANUAL }

const PHYSICS_TICKS := "physics/common/physics_ticks_per_second"
const ASSEMBLY_NAME := "dotnet/project/assembly_name"
## The tick rate the tutorials and tick-based durations assume.
const RECOMMENDED_PHYSICS_TICKS := 60
const ACTION_DEADZONE := 0.5
const FOLDERS: PackedStringArray = ["units", "buildings", "data", "maps", "ui"]
## Template sources: script_templates/<BaseClass>/<name>.gd, copied to <root>/script_templates/.
const TEMPLATE_SOURCE := "res://addons/cohors/editor/script_templates"
const TEMPLATE_TARGET := "script_templates"
## A framework C# script: it instantiates only when the C# assembly is built.
const DOTNET_PROBE := "res://addons/cohors/dotnet/Economy/EconomyModule.cs"
const FIX := "run Project > Tools > Cohors: Set up project..."
## Godot's own default for physics ticks per second.
const ENGINE_PHYSICS_TICKS := 60

var store: Object = ProjectSettings
var root := "res://"
## Plan the optional folder layout and script templates.
var create_folders := true
var copy_templates := true


## Every InputMap action a Cohors manager reads, with its default events. Camera panning uses the
## built-in ui_up/ui_down/ui_left/ui_right actions, which every project has.
static func default_actions() -> Dictionary:
	var actions := {
		"select": [_mouse(MOUSE_BUTTON_LEFT)],
		"command": [_mouse(MOUSE_BUTTON_RIGHT)],
		"queue_order": [_key(KEY_SHIFT)],
		"attack_move": [_key(KEY_A)],
		"hold_position": [_key(KEY_H)],
		"zoom_in": [_mouse(MOUSE_BUTTON_WHEEL_UP)],
		"zoom_out": [_mouse(MOUSE_BUTTON_WHEEL_DOWN)],
		"camera_rotate": [_mouse(MOUSE_BUTTON_MIDDLE)],
	}
	for digit in 10:
		actions[SelectionManager.CONTROL_GROUP_ACTION % digit] = [_key(KEY_0 + digit)]
		actions[SelectionManager.CONTROL_GROUP_SAVE_ACTION % digit] = [_key(KEY_0 + digit, true)]
	return actions


## Every item, in a stable order: input actions, settings, the C# project, folders, templates.
## Each is {kind, key, status, current, value, note}: `current` is what the project has now (null
## when absent) and `value` what apply() would write.
func plan() -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var actions := default_actions()
	for action: String in actions:
		var key := "input/" + action
		if store.has_setting(key):
			items.append(_item(Kind.INPUT, action, Status.OK, _describe_events(store.get_setting(key)), null, ""))
		else:
			var value := {"deadzone": ACTION_DEADZONE, "events": actions[action]}
			items.append(_item(Kind.INPUT, action, Status.ADD, null, value, _describe_events(value)))
	items.append(_setting(PHYSICS_TICKS, ENGINE_PHYSICS_TICKS, RECOMMENDED_PHYSICS_TICKS))
	items.append(_setting(ASSEMBLY_NAME, "", recommended_assembly_name()))
	items.append(_dotnet_item())
	if create_folders:
		for folder in FOLDERS:
			var path := root.path_join(folder)
			var exists := DirAccess.dir_exists_absolute(path)
			items.append(_item(Kind.FOLDER, path, Status.OK if exists else Status.ADD, path if exists else null, path, ""))
	if copy_templates:
		for source in template_sources():
			var target := root.path_join(TEMPLATE_TARGET).path_join(source.trim_prefix(TEMPLATE_SOURCE + "/"))
			var exists := FileAccess.file_exists(target)
			items.append(_item(Kind.TEMPLATE, target, Status.OK if exists else Status.ADD, target if exists else null, source, ""))
	return items


## The items apply() would make.
static func changes(items: Array[Dictionary]) -> Array[Dictionary]:
	return items.filter(func(item: Dictionary) -> bool: return item["status"] == Status.ADD)


## Makes every ADD item of `items`. Re-checks each one first, so nothing that appeared since the plan
## is overwritten. Returns one message per item that failed; does not save project.godot.
func apply(items: Array[Dictionary]) -> PackedStringArray:
	var errors := PackedStringArray()
	for item in changes(items):
		match item["kind"]:
			Kind.INPUT:
				var key: String = "input/" + item["key"]
				if not store.has_setting(key):
					store.set_setting(key, item["value"])
			Kind.SETTING:
				if _current(item["key"], item["current"]) == item["current"]:
					store.set_setting(item["key"], item["value"])
			Kind.FOLDER:
				var error := DirAccess.make_dir_recursive_absolute(item["key"])
				if error != OK:
					errors.append("could not create %s: %s" % [item["key"], error_string(error)])
			Kind.TEMPLATE:
				if not FileAccess.file_exists(item["key"]):
					var message := _copy(item["value"], item["key"])
					if not message.is_empty():
						errors.append(message)
	return errors


## The plan as CohorsValidation results for the headless command: a missing action, a setting not
## yet set, and a C# step to take are warnings (errors when `as_errors`). Folders and templates are
## optional and never reported.
func problems(as_errors := false) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	var severity := ModuleRegistry.Severity.ERROR if as_errors else ModuleRegistry.Severity.WARNING
	for item in plan():
		var message := ""
		if item["kind"] == Kind.INPUT and item["status"] == Status.ADD:
			message = "input action '%s' is missing (default %s); %s" % [item["key"], item["note"], FIX]
		elif item["kind"] == Kind.SETTING and item["status"] == Status.ADD:
			message = "%s is %s; recommended %s; %s" % [item["key"], var_to_str(item["current"]), var_to_str(item["value"]), FIX]
		elif item["kind"] == Kind.DOTNET and item["status"] == Status.MANUAL:
			message = item["note"]
		if not message.is_empty():
			results.append({"severity": severity, "source": "setup", "message": message})
	return results


## One readable line per item, for the dialog and the headless command.
static func describe(item: Dictionary) -> String:
	var label: String = ["Input action", "Setting", "Folder", "Script template", "C# project"][item["kind"]]
	match item["status"]:
		Status.ADD:
			if item["kind"] == Kind.INPUT:
				return "add  %s %s: %s" % [label, item["key"], item["note"]]
			if item["kind"] == Kind.SETTING:
				return "set  %s %s: %s -> %s" % [label, item["key"], var_to_str(item["current"]), var_to_str(item["value"])]
			return "add  %s %s" % [label, item["key"]]
		Status.KEEP:
			return "keep %s %s: %s (recommended %s)" % [label, item["key"], var_to_str(item["current"]), var_to_str(item["value"])]
		Status.MANUAL:
			return "todo %s: %s" % [label, item["note"]]
	if item["kind"] == Kind.INPUT or item["kind"] == Kind.SETTING:
		return "ok   %s %s: %s" % [label, item["key"], item["current"] if item["kind"] == Kind.INPUT else var_to_str(item["current"])]
	if item["kind"] == Kind.DOTNET:
		return "ok   %s: %s" % [label, item["note"]]
	return "ok   %s %s" % [label, item["key"]]


## The .csproj name when the project has exactly one at `root`, else the project name without
## characters an assembly name cannot hold (what Godot names the solution it creates).
func recommended_assembly_name() -> String:
	var projects := _csprojs()
	if projects.size() == 1:
		return projects[0].get_basename()
	var name := ""
	var project_name := String(store.get_setting("application/config/name")) if store.has_setting("application/config/name") else ""
	for character in project_name:
		if character == "_" or character == "-" or character == "." or character.is_valid_ascii_identifier() or character.is_valid_int():
			name += character
	return name if not name.is_empty() else "UnnamedProject"


## res:// paths of every template the addon ships, sorted.
static func template_sources() -> PackedStringArray:
	var paths := PackedStringArray()
	for base in DirAccess.get_directories_at(TEMPLATE_SOURCE):
		for file_name in DirAccess.get_files_at(TEMPLATE_SOURCE.path_join(base)):
			if file_name.get_extension() == "gd":
				paths.append(TEMPLATE_SOURCE.path_join(base).path_join(file_name))
	paths.sort()
	return paths


func _setting(key: String, engine_default: Variant, recommended: Variant) -> Dictionary:
	var current: Variant = _current(key, engine_default)
	var status := Status.OK
	if current != recommended:
		status = Status.ADD if current == engine_default else Status.KEEP
	return _item(Kind.SETTING, key, status, current, recommended, "")


func _current(key: String, engine_default: Variant) -> Variant:
	return store.get_setting(key) if store.has_setting(key) else engine_default


func _dotnet_item() -> Dictionary:
	if _csprojs().is_empty():
		return _item(Kind.DOTNET, "csproj", Status.MANUAL, null, null,
			"no C# project: choose Project > Tools > C# > Create C# solution, then press Build (or run `dotnet build` in the project folder)")
	if not _dotnet_built():
		return _item(Kind.DOTNET, "build", Status.MANUAL, null, null,
			"the C# assembly is not built: press Build in the editor toolbar, or run `dotnet build` in the project folder, then reopen the project")
	return _item(Kind.DOTNET, "build", Status.OK, null, null, "the C# assembly is built")


func _csprojs() -> PackedStringArray:
	var files := PackedStringArray()
	for file_name in DirAccess.get_files_at(root):
		if file_name.get_extension() == "csproj":
			files.append(file_name)
	files.sort()
	return files


static func _dotnet_built() -> bool:
	if not ResourceLoader.exists(DOTNET_PROBE):
		return false
	var script := load(DOTNET_PROBE) as Script
	return script != null and script.can_instantiate()


## Copies `source` to the new file `target`. A file this run could not write completely is removed,
## so the next plan lists the template to add again instead of OK.
func _copy(source: String, target: String) -> String:
	var text := FileAccess.get_file_as_string(source)
	if text.is_empty():
		return "could not read %s: %s" % [source, error_string(FileAccess.get_open_error())]
	var error := DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	if error != OK:
		return "could not create %s: %s" % [target.get_base_dir(), error_string(error)]
	error = _write(target, text)
	if error != OK:
		if FileAccess.file_exists(target):
			DirAccess.remove_absolute(target)
		return "could not write %s: %s" % [target, error_string(error)]
	return ""


## Writes `text` to `path`: OK only when all of it was stored.
func _write(path: String, text: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	var stored := file.store_string(text)
	file.flush()
	var error := file.get_error()
	var complete := stored and error == OK and file.get_length() == text.to_utf8_buffer().size()
	file.close()
	if complete:
		return OK
	return error if error != OK else ERR_FILE_CANT_WRITE


static func _describe_events(value: Variant) -> String:
	if not value is Dictionary or not (value as Dictionary).has("events"):
		return "no events"
	var names := PackedStringArray()
	for event: InputEvent in value["events"]:
		if event != null:
			names.append(event.as_text().trim_suffix(" - Physical"))
	return ", ".join(names) if not names.is_empty() else "no events"


static func _item(kind: Kind, key: String, status: Status, current: Variant, value: Variant, note: String) -> Dictionary:
	return {"kind": kind, "key": key, "status": status, "current": current, "value": value, "note": note}


static func _mouse(button: MouseButton) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = true
	return event


static func _key(keycode: Key, ctrl := false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.ctrl_pressed = ctrl
	return event
