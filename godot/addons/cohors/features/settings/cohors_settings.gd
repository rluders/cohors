class_name CohorsSettings
extends RefCounted
## The player's settings (#418): one `ConfigFile` at `path` (`user://cohors_settings.cfg` by default) with an
## `input` section for key bindings and `audio` and `video` sections for values, plus any section a game adds.
##
## Make one at startup, register the game's own actions and values, then call `load_settings()`: it reads the
## file and applies everything (bindings to `InputMap`, volume to the Master bus, window mode to the window).
## A missing file gives the defaults; a file that cannot be read (kept as `<path>.bad`), or an entry with a
## wrong type or value or for an unregistered action or value, falls back to the default with a warning. `save_settings()` writes the file.
## Nothing here touches `project.godot`: the project's bindings are the defaults that `reset()` restores.
##
## Key rebinding is headless: `get_rebindable_actions()`, `get_binding(action)`, `rebind(action, event)`,
## `conflicts(action, event)`, `reset(action)`. A rebind replaces every event of the action with the one key or
## mouse button given; only rebound actions are stored, so a reset one follows the project's binding again.
## An action that was not registered is refused with an error. An options screen (#419) builds on this API.

## A value of `section`/`key` changed: through `set_value()`, `reset_value()` or `load_settings()`.
signal setting_changed(section: String, key: String, value: Variant)
## The bindings of `action` changed: through `rebind()`, `reset()` or `load_settings()`.
signal binding_changed(action: StringName)

const DEFAULT_PATH := "user://cohors_settings.cfg"
const SECTION_INPUT := "input"
const SECTION_AUDIO := "audio"
const SECTION_VIDEO := "video"
## Linear Master bus volume, 0 to 1 (default 1).
const MASTER_VOLUME := "master_volume"
## A `DisplayServer.WindowMode` (default: the project's `display/window/size/mode`).
const WINDOW_MODE := "window_mode"
## The actions the addon reads by default. Each one the project defines is rebindable from the start.
const COHORS_ACTIONS: Array[StringName] = [
	&"select", &"command", &"queue_order", &"attack_move", &"hold_position",
	&"zoom_in", &"zoom_out", &"camera_rotate",
	&"control_group_0", &"control_group_1", &"control_group_2", &"control_group_3", &"control_group_4",
	&"control_group_5", &"control_group_6", &"control_group_7", &"control_group_8", &"control_group_9",
	&"control_group_save_0", &"control_group_save_1", &"control_group_save_2", &"control_group_save_3",
	&"control_group_save_4", &"control_group_save_5", &"control_group_save_6", &"control_group_save_7",
	&"control_group_save_8", &"control_group_save_9",
]
const _MODIFIER_KEYS: Array[int] = [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]
const _ALL_DEVICES := -1

## The settings file. Set it before `load_settings()` and `save_settings()`.
var path: String = DEFAULT_PATH

## What `save_settings()` writes: the values set and the actions rebound, nothing else.
var _config := ConfigFile.new()
## section -> {key -> default value}, for every registered value.
var _defaults: Dictionary = {}
## section -> {key -> Callable(value)} that applies a value, and one that accepts it (returns a bool).
var _appliers: Dictionary = {}
var _validators: Dictionary = {}
## The rebindable actions in registration order, and action -> Array[InputEvent] of their defaults.
var _actions: Array[StringName] = []
var _default_events: Dictionary = {}
var _warnings := PackedStringArray()


func _init(settings_path: String = DEFAULT_PATH) -> void:
	path = settings_path
	register_setting(SECTION_AUDIO, MASTER_VOLUME, 1.0, _apply_master_volume)
	register_setting(SECTION_VIDEO, WINDOW_MODE, int(ProjectSettings.get_setting("display/window/size/mode", DisplayServer.WINDOW_MODE_WINDOWED)), _apply_window_mode, _is_window_mode)
	for action in COHORS_ACTIONS:
		if InputMap.has_action(action):
			register_action(action)


## Reads the file at `path` and applies every binding and value. Returns OK when there was no file (the
## defaults apply), or the `ConfigFile.load()` error when the file could not be read (the defaults apply,
## with a warning). Register the game's actions and values before calling it: entries for anything else
## are dropped with a warning.
func load_settings() -> Error:
	_warnings.clear()
	_config = ConfigFile.new()
	var result := OK
	if FileAccess.file_exists(path):
		var file := ConfigFile.new()
		result = file.load(path)
		if result != OK:
			_warn("cannot read %s (%s); using the default settings, the file is kept as %s" % [path, error_string(result), _keep_unreadable()])
		else:
			_read(file)
	for action in _actions:
		_write_input_map(action, _stored_events(action))
		binding_changed.emit(action)
	for section: String in _defaults:
		for key: String in _defaults[section]:
			_apply(section, key)
	return result


## Writes the values set and the actions rebound to `path`. Returns the `ConfigFile.save()` error.
func save_settings() -> Error:
	var result := _config.save(path)
	if result != OK:
		push_error("CohorsSettings: cannot write %s (%s)" % [path, error_string(result)])
	return result


## What the last `load_settings()` fell back on, one line per warning.
func get_warnings() -> PackedStringArray:
	return _warnings.duplicate()


# --- Values -----------------------------------------------------------------------------------------------


## Adds a value a game stores, with its default, an optional `apply` Callable(value) run whenever the value is
## loaded, set or reset, and an optional `validate` Callable(value) -> bool. The type of `default_value` is the
## only type `set_value()` accepts (an int is taken for a float), and `validate` can narrow it further (a range,
## an enum): `set_value()` refuses a value it rejects, and `load_settings()` uses the default with a warning.
## Registering an existing key replaces its default, applier and validator. Refuses the `input` section (use
## `register_action()`) and an empty section or key.
func register_setting(section: String, key: String, default_value: Variant, apply: Callable = Callable(), validate: Callable = Callable()) -> bool:
	if section.is_empty() or key.is_empty() or section == SECTION_INPUT:
		push_error("CohorsSettings: cannot register the value '%s/%s'" % [section, key])
		return false
	if not _defaults.has(section):
		_defaults[section] = {}
		_appliers[section] = {}
		_validators[section] = {}
	_defaults[section][key] = default_value
	_appliers[section][key] = apply
	_validators[section][key] = validate
	return true


func has_setting(section: String, key: String) -> bool:
	return _defaults.has(section) and (_defaults[section] as Dictionary).has(key)


## The current value of `section`/`key`, or null (with an error) for one that is not registered.
func get_value(section: String, key: String) -> Variant:
	if not has_setting(section, key):
		push_error("CohorsSettings: unknown setting '%s/%s'" % [section, key])
		return null
	return _config.get_value(section, key, _defaults[section][key])


## Sets and applies a value. Refuses an unregistered key, a value of another type than its default, or one
## its validator rejects (for `video/window_mode`, anything that is not a `DisplayServer.WindowMode`).
func set_value(section: String, key: String, value: Variant) -> bool:
	if not has_setting(section, key):
		push_error("CohorsSettings: unknown setting '%s/%s'" % [section, key])
		return false
	var accepted: Variant = _accepted(_defaults[section][key], value)
	if accepted == null:
		push_error("CohorsSettings: '%s/%s' takes a %s, not a %s" % [section, key, type_string(typeof(_defaults[section][key])), type_string(typeof(value))])
		return false
	if not _valid(section, key, accepted):
		push_error("CohorsSettings: %s is not a valid value for '%s/%s'" % [accepted, section, key])
		return false
	_config.set_value(section, key, accepted)
	_apply(section, key)
	return true


## Puts a value back to its default and applies it.
func reset_value(section: String, key: String) -> bool:
	if not has_setting(section, key):
		push_error("CohorsSettings: unknown setting '%s/%s'" % [section, key])
		return false
	_erase(section, key)
	_apply(section, key)
	return true


# --- Key bindings -----------------------------------------------------------------------------------------


## Makes `action` rebindable. Its defaults are `default_events` when given (the action is added to
## `InputMap` if it is missing), else the project's `input/<action>` setting, else its current `InputMap`
## events: for an action added in code, pass `default_events`, or a rebind made before this call becomes
## the default that `reset()` restores. Refuses an action `InputMap` does not have when no `default_events` are given.
func register_action(action: StringName, default_events: Array[InputEvent] = []) -> bool:
	if action.is_empty():
		push_error("CohorsSettings: cannot register an empty action")
		return false
	var defaults: Array[InputEvent] = []
	if not default_events.is_empty():
		defaults = default_events
		if not InputMap.has_action(action):
			InputMap.add_action(action)
			_write_input_map(action, defaults)
	elif not InputMap.has_action(action):
		push_error("CohorsSettings: InputMap has no action '%s'" % action)
		return false
	elif ProjectSettings.has_setting("input/" + action):
		var setting: Variant = ProjectSettings.get_setting("input/" + action)
		if setting is Dictionary:
			for event: Variant in (setting as Dictionary).get("events", []):
				if event is InputEvent:
					defaults.append(event)
	else:
		defaults = InputMap.action_get_events(action)
	var copies: Array[InputEvent] = []
	for event in defaults:
		copies.append(event.duplicate())
	_default_events[action] = copies
	if not _actions.has(action):
		_actions.append(action)
	return true


## The rebindable actions: the Cohors actions the project defines, then the ones the game registered.
func get_rebindable_actions() -> Array[StringName]:
	return _actions.duplicate()


func is_rebindable(action: StringName) -> bool:
	return _actions.has(action)


## The first event bound to `action` (the one a rebind sets), or null when it has none or is not rebindable.
func get_binding(action: StringName) -> InputEvent:
	var events := get_bindings(action)
	return null if events.is_empty() else events[0]


## Every event bound to `action` in `InputMap`; empty (with an error) when it is not rebindable.
func get_bindings(action: StringName) -> Array[InputEvent]:
	if not _known(action):
		return []
	return InputMap.action_get_events(action)


## The project (or registered) default events of `action`.
func get_default_bindings(action: StringName) -> Array[InputEvent]:
	if not _known(action):
		return []
	var copies: Array[InputEvent] = []
	for event: InputEvent in _default_events[action]:
		copies.append(event.duplicate())
	return copies


## Binds `action` to `event` alone, an `InputEventKey` or `InputEventMouseButton` (a captured press works:
## the state, position and device are dropped, a key keeps its physical key when it has one, and a modifier
## key keeps no modifiers). Writes `InputMap` now and the settings on the next `save_settings()`. Refuses an
## action that is not rebindable or another kind of event. A rebind that conflicts is not refused: check
## `conflicts()` first.
func rebind(action: StringName, event: InputEvent) -> bool:
	if not _known(action):
		return false
	var binding := _binding_of(event)
	if binding == null:
		push_error("CohorsSettings: '%s' takes a key or a mouse button, not %s" % [action, "null" if event == null else event.get_class()])
		return false
	var events: Array[InputEvent] = [binding]
	_write_input_map(action, events)
	_config.set_value(SECTION_INPUT, action, [_encode(binding)])
	binding_changed.emit(action)
	return true


## The other rebindable actions bound to `event`, or to any current event of `action` when `event` is null.
## Modifiers count: Shift+A does not conflict with A. A physical key and a logical key conflict when the
## keyboard layout maps one onto the other (a captured press carries both; a stored binding is mapped through
## `DisplayServer.keyboard_get_keycode_from_physical()`). Empty (with an error) when `action` is not rebindable.
func conflicts(action: StringName, event: InputEvent = null) -> Array[StringName]:
	var found: Array[StringName] = []
	if not _known(action):
		return found
	var probes: Array[InputEvent] = []
	if event == null:
		probes = InputMap.action_get_events(action)
	else:
		probes.append(_probe_of(event))
	for other in _actions:
		if other == action:
			continue
		if _any_match(probes, InputMap.action_get_events(other)):
			found.append(other)
	return found


## Every rebindable action that shares an event with another: action -> Array[StringName] of the others.
func all_conflicts() -> Dictionary:
	var found: Dictionary = {}
	for action in _actions:
		var others := conflicts(action)
		if not others.is_empty():
			found[action] = others
	return found


## Puts `action` back to its default events, in `InputMap` and in the settings.
func reset(action: StringName) -> bool:
	if not _known(action):
		return false
	_erase(SECTION_INPUT, action)
	_write_input_map(action, _default_events[action])
	binding_changed.emit(action)
	return true


## Puts every rebindable action back to its default events.
func reset_all_bindings() -> void:
	for action in _actions:
		reset(action)


# --- Internals --------------------------------------------------------------------------------------------


func _read(file: ConfigFile) -> void:
	for section in file.get_sections():
		for key in file.get_section_keys(section):
			var value: Variant = file.get_value(section, key)
			if section == SECTION_INPUT:
				if not _actions.has(StringName(key)):
					_warn("%s: '%s' is not a rebindable action; ignored" % [path, key])
				elif _decode_events(value).is_empty():
					_warn("%s: the binding of '%s' is not valid; using its default" % [path, key])
				else:
					_config.set_value(section, key, value)
			elif not has_setting(section, key):
				_warn("%s: '%s/%s' is not a registered setting; ignored" % [path, section, key])
			else:
				var accepted: Variant = _accepted(_defaults[section][key], value)
				if accepted == null:
					_warn("%s: '%s/%s' is not a %s; using its default" % [path, section, key, type_string(typeof(_defaults[section][key]))])
				elif not _valid(section, key, accepted):
					_warn("%s: %s is not a valid value for '%s/%s'; using its default" % [path, accepted, section, key])
				else:
					_config.set_value(section, key, accepted)


func _stored_events(action: StringName) -> Array[InputEvent]:
	if _config.has_section_key(SECTION_INPUT, action):
		return _decode_events(_config.get_value(SECTION_INPUT, action))
	return _default_events[action]


func _write_input_map(action: StringName, events: Array[InputEvent]) -> void:
	InputMap.action_erase_events(action)
	for event in events:
		InputMap.action_add_event(action, event.duplicate())


func _apply(section: String, key: String) -> void:
	var value: Variant = get_value(section, key)
	var apply: Callable = _appliers[section][key]
	if apply.is_valid():
		apply.call(value)
	setting_changed.emit(section, key, value)


func _erase(section: String, key: String) -> void:
	if _config.has_section_key(section, key):
		_config.erase_section_key(section, key)


func _known(action: StringName) -> bool:
	if _actions.has(action):
		return true
	push_error("CohorsSettings: '%s' is not a rebindable action" % action)
	return false


func _warn(message: String) -> void:
	_warnings.append(message)
	push_warning("CohorsSettings: " + message)


func _valid(section: String, key: String, value: Variant) -> bool:
	var validate: Callable = _validators[section][key]
	return not validate.is_valid() or bool(validate.call(value))


## Copies an unreadable settings file to `<path>.bad` so that a later save does not lose what it held;
## returns the copy's path, or a note when the copy failed.
func _keep_unreadable() -> String:
	var backup := path + ".bad"
	var copied := DirAccess.copy_absolute(path, backup)
	return backup if copied == OK else "nothing (copying it to %s failed: %s)" % [backup, error_string(copied)]


## `value` as the type of `default_value`, or null when it is another type.
static func _accepted(default_value: Variant, value: Variant) -> Variant:
	if typeof(value) == typeof(default_value):
		return value
	if typeof(default_value) == TYPE_FLOAT and typeof(value) == TYPE_INT:
		return float(value)
	return null


## Whether a press of one of `events` fires one of `others`, or the other way round. `is_match` reads the
## receiver's codes only (logical when it has one, else physical), so each side is tested as a full press.
static func _any_match(events: Array[InputEvent], others: Array[InputEvent]) -> bool:
	for event in events:
		var press := _as_press(event)
		for other in others:
			if other.is_match(press, true) or event.is_match(_as_press(other), true):
				return true
	return false


## The binding `rebind` would store for `event`, keeping the logical and physical codes a captured press has,
## for conflict checks; any other kind of event is returned as it is.
static func _probe_of(event: InputEvent) -> InputEvent:
	var probe := _binding_of(event)
	if probe == null:
		return event
	if event is InputEventKey:
		var key := probe as InputEventKey
		key.keycode = (event as InputEventKey).keycode
		key.physical_keycode = (event as InputEventKey).physical_keycode
	return probe


## A key event with both codes filled in, as a key press under the current layout would have them.
static func _as_press(event: InputEvent) -> InputEvent:
	if not event is InputEventKey:
		return event
	var press := event.duplicate() as InputEventKey
	if press.keycode == KEY_NONE and press.physical_keycode != KEY_NONE:
		var mapped := DisplayServer.keyboard_get_keycode_from_physical(press.physical_keycode)
		press.keycode = mapped if mapped != KEY_NONE else press.physical_keycode
	elif press.physical_keycode == KEY_NONE and press.keycode != KEY_NONE:
		# No reverse mapping exists; the US layout, where the codes coincide, is the best guess.
		press.physical_keycode = press.keycode
	return press


## A clean, all-devices copy of a key or mouse button event, or null for anything else.
static func _binding_of(event: InputEvent) -> InputEvent:
	if event is InputEventKey:
		var key := event as InputEventKey
		var binding := InputEventKey.new()
		if key.physical_keycode != KEY_NONE:
			binding.physical_keycode = key.physical_keycode
		elif key.keycode != KEY_NONE:
			binding.keycode = key.keycode
		else:
			return null
		var code := binding.physical_keycode if binding.physical_keycode != KEY_NONE else binding.keycode
		if not _MODIFIER_KEYS.has(code):
			_copy_modifiers(key, binding)
		binding.device = _ALL_DEVICES
		return binding
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_NONE:
			return null
		var binding := InputEventMouseButton.new()
		binding.button_index = button.button_index
		_copy_modifiers(button, binding)
		binding.device = _ALL_DEVICES
		return binding
	return null


static func _copy_modifiers(from: InputEventWithModifiers, to: InputEventWithModifiers) -> void:
	to.shift_pressed = from.shift_pressed
	to.ctrl_pressed = from.ctrl_pressed
	to.alt_pressed = from.alt_pressed
	to.meta_pressed = from.meta_pressed


## The file form of a binding: a Dictionary of plain values (no serialized objects).
static func _encode(event: InputEvent) -> Dictionary:
	var data := {}
	if event is InputEventKey:
		var key := event as InputEventKey
		data = {"type": "key", "physical_keycode": int(key.physical_keycode), "keycode": int(key.keycode)}
	else:
		data = {"type": "mouse_button", "button_index": int((event as InputEventMouseButton).button_index)}
	var modifiers := event as InputEventWithModifiers
	data["shift"] = modifiers.shift_pressed
	data["ctrl"] = modifiers.ctrl_pressed
	data["alt"] = modifiers.alt_pressed
	data["meta"] = modifiers.meta_pressed
	return data


## The bindings stored for an action, or empty when any entry is not a valid binding.
static func _decode_events(value: Variant) -> Array[InputEvent]:
	var events: Array[InputEvent] = []
	if not value is Array or (value as Array).is_empty():
		return events
	for data: Variant in value:
		var event := _decode(data)
		if event == null:
			return [] as Array[InputEvent]
		events.append(event)
	return events


static func _decode(data: Variant) -> InputEvent:
	if not data is Dictionary:
		return null
	var entry := data as Dictionary
	for flag in ["shift", "ctrl", "alt", "meta"]:
		if typeof(entry.get(flag, false)) != TYPE_BOOL:
			return null
	var raw: InputEvent = null
	match entry.get("type"):
		"key":
			var physical: Variant = entry.get("physical_keycode", 0)
			var keycode: Variant = entry.get("keycode", 0)
			if typeof(physical) != TYPE_INT or typeof(keycode) != TYPE_INT:
				return null
			var key := InputEventKey.new()
			key.physical_keycode = physical
			key.keycode = keycode
			raw = key
		"mouse_button":
			var index: Variant = entry.get("button_index", 0)
			if typeof(index) != TYPE_INT:
				return null
			var button := InputEventMouseButton.new()
			button.button_index = index
			raw = button
		_:
			return null
	var modifiers := raw as InputEventWithModifiers
	modifiers.shift_pressed = entry.get("shift", false)
	modifiers.ctrl_pressed = entry.get("ctrl", false)
	modifiers.alt_pressed = entry.get("alt", false)
	modifiers.meta_pressed = entry.get("meta", false)
	return _binding_of(raw)


static func _apply_master_volume(value: Variant) -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(clampf(value, 0.0001, 1.0)))


static func _is_window_mode(value: Variant) -> bool:
	return value >= DisplayServer.WINDOW_MODE_WINDOWED and value <= DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN


static func _apply_window_mode(value: Variant) -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_mode(value)
