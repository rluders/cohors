extends GdUnitTestSuite
## #418: CohorsSettings, the settings file and key rebinding. Every test restores InputMap from the
## project settings, the Master volume and the window mode, and deletes its settings files.

const PATH := "user://test_cohors_settings.cfg"
const BACKUP := PATH + ".bad"

var _master_db: float
var _window_mode: DisplayServer.WindowMode


func before_test() -> void:
	_master_db = AudioServer.get_bus_volume_db(0)
	_window_mode = DisplayServer.window_get_mode()
	_delete_files()


func after_test() -> void:
	InputMap.load_from_project_settings()
	AudioServer.set_bus_volume_db(0, _master_db)
	# A graphical run applies window_mode (headless skips it); later suites must not inherit fullscreen.
	if DisplayServer.window_get_mode() != _window_mode:
		DisplayServer.window_set_mode(_window_mode)
	_delete_files()


func _delete_files() -> void:
	for file in [PATH, BACKUP]:
		if FileAccess.file_exists(file):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(file))


func _settings() -> CohorsSettings:
	return CohorsSettings.new(PATH)


func _key(code: Key, shift := false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.shift_pressed = shift
	event.pressed = true
	return event


func _mouse(index: MouseButton) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = index
	event.pressed = true
	event.position = Vector2(12, 34)
	return event


## Every rebindable action's InputMap events, as text, for comparing two InputMap states.
func _input_map(settings: CohorsSettings) -> Dictionary:
	var state := {}
	for action in settings.get_rebindable_actions():
		var texts: Array[String] = []
		for event in InputMap.action_get_events(action):
			texts.append(var_to_str(event))
		state[action] = texts
	return state


func _write_file(text: String) -> void:
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func test_cohors_actions_are_rebindable_with_project_defaults() -> void:
	var settings := _settings()
	var actions := settings.get_rebindable_actions()
	for action in [&"select", &"command", &"queue_order", &"attack_move", &"hold_position", &"camera_rotate", &"control_group_0", &"control_group_save_9"]:
		assert_bool(actions.has(action)).override_failure_message("%s is not rebindable" % action).is_true()
	var binding := settings.get_binding(&"attack_move") as InputEventKey
	assert_int(binding.physical_keycode).is_equal(KEY_A)


func test_rebind_then_save_and_load_gives_the_same_input_map() -> void:
	var settings := _settings()
	assert_bool(settings.rebind(&"attack_move", _key(KEY_Q))).is_true()
	assert_bool(settings.rebind(&"camera_rotate", _mouse(MOUSE_BUTTON_RIGHT))).is_true()
	assert_bool(settings.rebind(&"control_group_save_1", _key(KEY_1, true))).is_true()
	var rebound := _input_map(settings)
	assert_int((settings.get_binding(&"attack_move") as InputEventKey).physical_keycode).is_equal(KEY_Q)
	assert_int(settings.save_settings()).is_equal(OK)

	InputMap.load_from_project_settings()
	assert_int((InputMap.action_get_events(&"attack_move")[0] as InputEventKey).physical_keycode).is_equal(KEY_A)

	var loaded := _settings()
	assert_int(loaded.load_settings()).is_equal(OK)
	assert_dict(_input_map(loaded)).is_equal(rebound)
	assert_array(loaded.get_warnings()).is_empty()
	# The rebound key fires the action; the old one does not.
	assert_bool(InputMap.event_is_action(_key(KEY_Q), &"attack_move", true)).is_true()
	assert_bool(InputMap.event_is_action(_key(KEY_A), &"attack_move", true)).is_false()
	assert_bool(InputMap.event_is_action(_mouse(MOUSE_BUTTON_RIGHT), &"camera_rotate", true)).is_true()
	assert_bool(InputMap.event_is_action(_key(KEY_1, true), &"control_group_save_1", true)).is_true()


func test_project_settings_are_never_rewritten() -> void:
	var before: Variant = var_to_str(ProjectSettings.get_setting("input/attack_move"))
	var settings := _settings()
	settings.rebind(&"attack_move", _key(KEY_Q))
	settings.save_settings()
	assert_str(var_to_str(ProjectSettings.get_setting("input/attack_move"))).is_equal(before)
	var file := ConfigFile.new()
	assert_int(file.load(PATH)).is_equal(OK)
	assert_array(file.get_section_keys(CohorsSettings.SECTION_INPUT)).contains_exactly(["attack_move"])


func test_a_captured_press_is_stored_as_a_clean_binding() -> void:
	var settings := _settings()
	var press := _key(KEY_Z)
	press.keycode = KEY_Z
	press.unicode = 122
	press.device = 3
	settings.rebind(&"hold_position", press)
	var binding := settings.get_binding(&"hold_position") as InputEventKey
	assert_int(binding.physical_keycode).is_equal(KEY_Z)
	assert_int(binding.keycode).is_equal(KEY_NONE)
	assert_bool(binding.pressed).is_false()
	assert_int(binding.device).is_equal(-1)
	# Shift pressed on its own carries shift_pressed; the binding keeps no modifier.
	settings.rebind(&"queue_order", _key(KEY_CTRL, true))
	assert_bool((settings.get_binding(&"queue_order") as InputEventKey).shift_pressed).is_false()
	settings.rebind(&"camera_rotate", _mouse(MOUSE_BUTTON_XBUTTON1))
	var mouse := settings.get_binding(&"camera_rotate")
	assert_int((mouse as InputEventMouseButton).button_index).is_equal(MOUSE_BUTTON_XBUTTON1)
	assert_vector((mouse as InputEventMouseButton).position).is_equal(Vector2.ZERO)


func test_conflicts() -> void:
	var settings := _settings()
	assert_array(settings.conflicts(&"attack_move")).is_empty()
	assert_dict(settings.all_conflicts()).is_empty()
	# A candidate key that hold_position already uses.
	assert_array(settings.conflicts(&"attack_move", _key(KEY_H))).contains_exactly([&"hold_position"])
	# Modifiers count: Shift+H is not H.
	assert_array(settings.conflicts(&"attack_move", _key(KEY_H, true))).is_empty()
	# Rebinding into a conflict is allowed and then reported both ways.
	assert_bool(settings.rebind(&"hold_position", _key(KEY_A))).is_true()
	assert_array(settings.conflicts(&"hold_position")).contains_exactly([&"attack_move"])
	assert_array(settings.conflicts(&"attack_move")).contains_exactly([&"hold_position"])
	assert_dict(settings.all_conflicts()).is_equal({&"attack_move": [&"hold_position"], &"hold_position": [&"attack_move"]})
	# Mouse buttons too.
	assert_array(settings.conflicts(&"attack_move", _mouse(MOUSE_BUTTON_LEFT))).contains_exactly([&"select"])


func test_reset() -> void:
	var settings := _settings()
	var defaults := _input_map(settings)
	settings.rebind(&"attack_move", _key(KEY_Q))
	settings.rebind(&"hold_position", _key(KEY_A))
	settings.save_settings()
	assert_bool(settings.reset(&"attack_move")).is_true()
	assert_int((settings.get_binding(&"attack_move") as InputEventKey).physical_keycode).is_equal(KEY_A)
	settings.reset_all_bindings()
	assert_dict(_input_map(settings)).is_equal(defaults)
	settings.save_settings()

	# A reset survives the file: nothing is stored for the actions, so the next start uses the defaults.
	var file := ConfigFile.new()
	file.load(PATH)
	assert_bool(file.has_section(CohorsSettings.SECTION_INPUT)).is_false()
	settings.rebind(&"attack_move", _key(KEY_Q))
	var loaded := _settings()
	loaded.load_settings()
	assert_dict(_input_map(loaded)).is_equal(defaults)


func test_an_unknown_action_is_refused() -> void:
	var settings := _settings()
	assert_error(func() -> void: settings.rebind(&"no_such_action", _key(KEY_Q))).is_push_error("CohorsSettings: 'no_such_action' is not a rebindable action")
	assert_bool(InputMap.has_action(&"no_such_action")).is_false()
	assert_error(func() -> void: settings.reset(&"no_such_action")).is_push_error("CohorsSettings: 'no_such_action' is not a rebindable action")
	assert_error(func() -> void: settings.register_action(&"no_such_action")).is_push_error("CohorsSettings: InputMap has no action 'no_such_action'")
	assert_bool(settings.is_rebindable(&"no_such_action")).is_false()
	# An InputMap action the game did not register (ui_accept) is not rebindable either.
	var accept_before := var_to_str(InputMap.action_get_events(&"ui_accept"))
	assert_error(func() -> void: settings.rebind(&"ui_accept", _key(KEY_Q))).is_push_error("CohorsSettings: 'ui_accept' is not a rebindable action")
	assert_str(var_to_str(InputMap.action_get_events(&"ui_accept"))).is_equal(accept_before)
	# Something that is not a key or a mouse button is refused and changes nothing.
	assert_error(func() -> void: settings.rebind(&"attack_move", InputEventJoypadButton.new())).is_push_error("CohorsSettings: 'attack_move' takes a key or a mouse button, not InputEventJoypadButton")
	assert_int((settings.get_binding(&"attack_move") as InputEventKey).physical_keycode).is_equal(KEY_A)


func test_a_corrupt_file_falls_back_to_the_defaults_with_a_warning() -> void:
	var settings := _settings()
	var defaults := _input_map(settings)
	var corrupt := "[input\nattack_move = [ {\"type\": \"key\" ,,, not a config file"
	_write_file(corrupt)
	var result := settings.load_settings()
	assert_int(result).is_not_equal(OK)
	assert_dict(_input_map(settings)).is_equal(defaults)
	assert_float(settings.get_value(CohorsSettings.SECTION_AUDIO, CohorsSettings.MASTER_VOLUME)).is_equal(1.0)
	assert_int(settings.get_warnings().size()).is_equal(1)
	assert_str(settings.get_warnings()[0]).contains("using the default settings")
	# The unreadable file is kept, so a save with the defaults does not lose what it held.
	assert_str(settings.get_warnings()[0]).contains(BACKUP)
	assert_str(FileAccess.get_file_as_string(BACKUP)).is_equal(corrupt)
	assert_int(settings.save_settings()).is_equal(OK)
	assert_str(FileAccess.get_file_as_string(BACKUP)).is_equal(corrupt)


func test_bad_entries_fall_back_one_by_one_with_a_warning() -> void:
	var settings := _settings()
	var defaults := _input_map(settings)
	_write_file("\n".join([
		"[input]",
		"attack_move=[{\"type\": \"key\", \"physical_keycode\": 81, \"keycode\": 0}]",
		"hold_position=\"not a binding\"",
		"no_such_action=[{\"type\": \"key\", \"physical_keycode\": 82, \"keycode\": 0}]",
		"[audio]",
		"master_volume=\"loud\"",
		"[video]",
		"unknown_value=3",
	]))
	assert_int(settings.load_settings()).is_equal(OK)
	assert_int((settings.get_binding(&"attack_move") as InputEventKey).physical_keycode).is_equal(KEY_Q)
	assert_array(_input_map(settings)[&"hold_position"]).is_equal(defaults[&"hold_position"])
	assert_float(settings.get_value(CohorsSettings.SECTION_AUDIO, CohorsSettings.MASTER_VOLUME)).is_equal(1.0)
	assert_int(settings.get_warnings().size()).is_equal(4)


func test_values_apply_and_round_trip() -> void:
	var settings := _settings()
	assert_bool(settings.set_value(CohorsSettings.SECTION_AUDIO, CohorsSettings.MASTER_VOLUME, 0.5)).is_true()
	assert_float(AudioServer.get_bus_volume_db(0)).is_equal_approx(linear_to_db(0.5), 0.001)
	assert_error(func() -> void: settings.set_value(CohorsSettings.SECTION_AUDIO, CohorsSettings.MASTER_VOLUME, "loud")).is_push_error("CohorsSettings: 'audio/master_volume' takes a float, not a String")
	assert_bool(settings.set_value(CohorsSettings.SECTION_VIDEO, CohorsSettings.WINDOW_MODE, DisplayServer.WINDOW_MODE_FULLSCREEN)).is_true()
	settings.save_settings()

	AudioServer.set_bus_volume_db(0, 0.0)
	var loaded := _settings()
	loaded.load_settings()
	assert_float(loaded.get_value(CohorsSettings.SECTION_AUDIO, CohorsSettings.MASTER_VOLUME)).is_equal(0.5)
	assert_int(loaded.get_value(CohorsSettings.SECTION_VIDEO, CohorsSettings.WINDOW_MODE)).is_equal(DisplayServer.WINDOW_MODE_FULLSCREEN)
	assert_float(AudioServer.get_bus_volume_db(0)).is_equal_approx(linear_to_db(0.5), 0.001)
	assert_bool(loaded.reset_value(CohorsSettings.SECTION_AUDIO, CohorsSettings.MASTER_VOLUME)).is_true()
	assert_float(AudioServer.get_bus_volume_db(0)).is_equal_approx(0.0, 0.001)


func test_a_game_adds_its_own_values_and_actions() -> void:
	var applied: Array = []
	var settings := _settings()
	assert_bool(settings.register_setting("gameplay", "health_bars", true, func(value: Variant) -> void: applied.append(value))).is_true()
	var build_key: Array[InputEvent] = [_key(KEY_B)]
	assert_bool(settings.register_action(&"test_build_menu", build_key)).is_true()
	assert_bool(InputMap.has_action(&"test_build_menu")).is_true()
	assert_bool(settings.get_rebindable_actions().has(&"test_build_menu")).is_true()
	assert_array(settings.conflicts(&"attack_move", _key(KEY_B))).contains_exactly([&"test_build_menu"])
	assert_error(func() -> void: settings.register_setting(CohorsSettings.SECTION_INPUT, "x", 1)).is_push_error("CohorsSettings: cannot register the value 'input/x'")

	settings.set_value("gameplay", "health_bars", false)
	settings.rebind(&"test_build_menu", _key(KEY_N))
	settings.save_settings()
	InputMap.load_from_project_settings()

	applied.clear()
	var loaded := _settings()
	loaded.register_setting("gameplay", "health_bars", true, func(value: Variant) -> void: applied.append(value))
	loaded.register_action(&"test_build_menu", build_key)
	loaded.load_settings()
	assert_array(applied).contains_exactly([false])
	assert_int((loaded.get_binding(&"test_build_menu") as InputEventKey).physical_keycode).is_equal(KEY_N)
	assert_bool(loaded.reset(&"test_build_menu")).is_true()
	assert_int((loaded.get_binding(&"test_build_menu") as InputEventKey).physical_keycode).is_equal(KEY_B)


func test_window_mode_out_of_range_is_refused_on_set_and_on_load() -> void:
	var settings := _settings()
	var default_mode: int = settings.get_value(CohorsSettings.SECTION_VIDEO, CohorsSettings.WINDOW_MODE)
	var invalid := DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN + 1
	assert_error(func() -> void: settings.set_value(CohorsSettings.SECTION_VIDEO, CohorsSettings.WINDOW_MODE, invalid)).is_push_error("CohorsSettings: %d is not a valid value for 'video/window_mode'" % invalid)
	assert_bool(settings.set_value(CohorsSettings.SECTION_VIDEO, CohorsSettings.WINDOW_MODE, -1)).is_false()
	assert_int(settings.get_value(CohorsSettings.SECTION_VIDEO, CohorsSettings.WINDOW_MODE)).is_equal(default_mode)
	settings.save_settings()
	var file := ConfigFile.new()
	file.load(PATH)
	assert_bool(file.has_section(CohorsSettings.SECTION_VIDEO)).is_false()

	_write_file("[video]\nwindow_mode=%d\n" % invalid)
	var loaded := _settings()
	assert_int(loaded.load_settings()).is_equal(OK)
	assert_int(loaded.get_value(CohorsSettings.SECTION_VIDEO, CohorsSettings.WINDOW_MODE)).is_equal(default_mode)
	assert_int(loaded.get_warnings().size()).is_equal(1)
	assert_str(loaded.get_warnings()[0]).contains("'video/window_mode'")
	# A save after that load does not keep the invalid value.
	loaded.save_settings()
	file = ConfigFile.new()
	file.load(PATH)
	assert_bool(file.has_section_key(CohorsSettings.SECTION_VIDEO, CohorsSettings.WINDOW_MODE)).is_false()


func test_a_game_validator_narrows_a_value() -> void:
	var settings := _settings()
	settings.register_setting("gameplay", "speed", 1, Callable(), func(value: Variant) -> bool: return value >= 1 and value <= 3)
	assert_bool(settings.set_value("gameplay", "speed", 3)).is_true()
	assert_bool(settings.set_value("gameplay", "speed", 4)).is_false()
	assert_int(settings.get_value("gameplay", "speed")).is_equal(3)


func test_appliers_are_kept_per_section_and_key() -> void:
	var calls: Array = []
	var settings := _settings()
	# Both would be "gameplay/hud/visible" as one joined id.
	settings.register_setting("gameplay/hud", "visible", true, func(value: Variant) -> void: calls.append(["section with a slash", value]))
	settings.register_setting("gameplay", "hud/visible", true, func(value: Variant) -> void: calls.append(["key with a slash", value]))
	settings.set_value("gameplay/hud", "visible", false)
	assert_array(calls).contains_exactly([["section with a slash", false]])
	calls.clear()
	settings.set_value("gameplay", "hud/visible", false)
	assert_array(calls).contains_exactly([["key with a slash", false]])
	calls.clear()
	settings.reset_value("gameplay/hud", "visible")
	assert_array(calls).contains_exactly([["section with a slash", true]])


func _logical_key(code: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	return event


func test_physical_and_logical_keys_conflict() -> void:
	var settings := _settings()
	# hold_position on logical H only (a game or an older binding); attack_move keeps physical A.
	InputMap.action_erase_events(&"hold_position")
	InputMap.action_add_event(&"hold_position", _logical_key(KEY_H))
	# A captured press of H carries both codes.
	var press := _key(KEY_H)
	press.keycode = KEY_H
	assert_array(settings.conflicts(&"attack_move", press)).contains_exactly([&"hold_position"])
	# A physical-only candidate is mapped through the layout.
	assert_array(settings.conflicts(&"attack_move", _key(KEY_H))).contains_exactly([&"hold_position"])
	# A logical-only candidate against attack_move's physical-only A default.
	assert_array(settings.conflicts(&"hold_position", _logical_key(KEY_A))).contains_exactly([&"attack_move"])
	# Stored bindings in mixed forms clash too, both ways.
	assert_bool(settings.rebind(&"attack_move", press)).is_true()
	assert_int((settings.get_binding(&"attack_move") as InputEventKey).keycode).is_equal(KEY_NONE)
	assert_dict(settings.all_conflicts()).is_equal({&"attack_move": [&"hold_position"], &"hold_position": [&"attack_move"]})
	# A different key is still no conflict.
	assert_array(settings.conflicts(&"attack_move", _logical_key(KEY_J))).is_empty()
