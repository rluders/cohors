extends GdUnitTestSuite
## #489: the demos' settings (DemoSettings over CohorsSettings) and the Settings screen: values apply
## at once, persist across a restart (a new store reading the same file), the presets set their values,
## and Reset to defaults. Each test uses its own file and viewport and restores the engine state.

const PATH := "user://test_demo_settings.cfg"

var _viewport: SubViewport
var _max_fps: int
var _master_db: float


func before_test() -> void:
	_delete_file()
	_max_fps = Engine.max_fps
	_master_db = AudioServer.get_bus_volume_db(0)
	_viewport = auto_free(SubViewport.new())
	_viewport.world_3d = World3D.new()
	add_child(_viewport)
	_viewport.world_3d.environment = Environment.new()


func after_test() -> void:
	Engine.max_fps = _max_fps
	AudioServer.set_bus_volume_db(0, _master_db)
	InputMap.load_from_project_settings()
	var defaults := DemoSettings.new(null, "user://test_demo_settings_unused.cfg")
	defaults.store.reset_value(DemoSettings.VIDEO, DemoSettings.SHADOW_QUALITY)
	_delete_file()


func _delete_file() -> void:
	if FileAccess.file_exists(PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))


func _settings(viewport: Viewport = _viewport) -> DemoSettings:
	var settings := DemoSettings.new(viewport, PATH)
	settings.load_settings()
	return settings


func _video(settings: DemoSettings, key: String) -> Variant:
	return settings.get_value(DemoSettings.VIDEO, key)


func test_the_defaults_are_the_medium_preset() -> void:
	var settings := _settings()
	assert_str(_video(settings, DemoSettings.QUALITY)).is_equal(DemoSettings.QUALITY_MEDIUM)
	for key: String in DemoSettings.PRESETS[DemoSettings.QUALITY_MEDIUM]:
		assert_that(_video(settings, key)).is_equal(DemoSettings.PRESETS[DemoSettings.QUALITY_MEDIUM][key])
	assert_float(_viewport.scaling_3d_scale).is_equal(1.0)


func test_each_preset_sets_its_listed_values_and_applies_them() -> void:
	var settings := _settings()
	for quality in [DemoSettings.QUALITY_LOW, DemoSettings.QUALITY_HIGH, DemoSettings.QUALITY_MEDIUM]:
		assert_bool(settings.set_value(DemoSettings.VIDEO, DemoSettings.QUALITY, quality)).is_true()
		var preset: Dictionary = DemoSettings.PRESETS[quality]
		for key: String in preset:
			assert_that(_video(settings, key)).override_failure_message("%s: %s" % [quality, key]).is_equal(preset[key])
		assert_float(_viewport.scaling_3d_scale).is_equal(preset[DemoSettings.RENDER_SCALE])
		assert_int(_viewport.msaa_2d).is_equal(preset[DemoSettings.MSAA_2D])
		assert_int(_viewport.msaa_3d).is_equal(preset[DemoSettings.MSAA_3D])
		assert_int(_viewport.positional_shadow_atlas_size).is_equal(DemoSettings.SHADOW_ATLAS_SIZES[preset[DemoSettings.SHADOW_QUALITY]])
		assert_bool(_viewport.world_3d.environment.ssao_enabled).is_equal(preset[DemoSettings.SSAO])
		assert_str(_video(settings, DemoSettings.QUALITY)).is_equal(quality)


func test_changing_a_preset_value_by_hand_makes_the_preset_custom() -> void:
	var settings := _settings()
	settings.set_value(DemoSettings.VIDEO, DemoSettings.QUALITY, DemoSettings.QUALITY_HIGH)
	settings.set_value(DemoSettings.VIDEO, DemoSettings.MSAA_3D, Viewport.MSAA_8X)
	assert_str(_video(settings, DemoSettings.QUALITY)).is_equal(DemoSettings.QUALITY_CUSTOM)
	assert_int(_viewport.msaa_3d).is_equal(Viewport.MSAA_8X)
	# Values outside the presets keep the preset.
	settings.set_value(DemoSettings.VIDEO, DemoSettings.QUALITY, DemoSettings.QUALITY_LOW)
	settings.set_value(DemoSettings.VIDEO, DemoSettings.MAX_FPS, 60)
	assert_str(_video(settings, DemoSettings.QUALITY)).is_equal(DemoSettings.QUALITY_LOW)


func test_values_apply_at_once() -> void:
	var settings := _settings()
	settings.set_value(DemoSettings.VIDEO, DemoSettings.MAX_FPS, 60)
	assert_int(Engine.max_fps).is_equal(60)
	settings.set_value(DemoSettings.VIDEO, DemoSettings.RENDER_SCALE, 1.5)
	assert_float(_viewport.scaling_3d_scale).is_equal(1.5)
	settings.set_value(DemoSettings.VIDEO, DemoSettings.SSAO, true)
	assert_bool(_viewport.world_3d.environment.ssao_enabled).is_true()
	settings.set_value(DemoSettings.AUDIO, DemoSettings.MASTER_VOLUME, 0.5)
	assert_float(AudioServer.get_bus_volume_db(0)).is_equal_approx(linear_to_db(0.5), 0.001)


func test_invalid_values_are_refused() -> void:
	var settings := _settings()
	assert_bool(settings.set_value(DemoSettings.VIDEO, DemoSettings.QUALITY, "ultra")).is_false()
	assert_bool(settings.set_value(DemoSettings.VIDEO, DemoSettings.RENDER_SCALE, 5.0)).is_false()
	assert_bool(settings.set_value(DemoSettings.VIDEO, DemoSettings.MSAA_3D, 9)).is_false()
	assert_bool(settings.set_value(DemoSettings.VIDEO, DemoSettings.SHADOW_QUALITY, 3)).is_false()
	assert_bool(settings.set_value(DemoSettings.DEMOS, DemoSettings.LAUNCHER_VARIANT, 4)).is_false()


func test_settings_persist_across_a_restart() -> void:
	var settings := _settings()
	settings.set_value(DemoSettings.VIDEO, DemoSettings.QUALITY, DemoSettings.QUALITY_LOW)
	settings.set_value(DemoSettings.VIDEO, DemoSettings.MSAA_2D, Viewport.MSAA_4X)
	settings.set_value(DemoSettings.VIDEO, DemoSettings.VSYNC, false)
	settings.set_value(DemoSettings.VIDEO, DemoSettings.MAX_FPS, 144)
	settings.set_value(DemoSettings.AUDIO, DemoSettings.MASTER_VOLUME, 0.25)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_G
	assert_bool(settings.rebind(&"attack_move", key)).is_true()
	InputMap.load_from_project_settings()
	Engine.max_fps = 0
	var other: SubViewport = auto_free(SubViewport.new())
	add_child(other)
	var restarted := _settings(other)
	assert_str(_video(restarted, DemoSettings.QUALITY)).is_equal(DemoSettings.QUALITY_CUSTOM)
	assert_float(_video(restarted, DemoSettings.RENDER_SCALE)).is_equal(0.75)
	assert_int(_video(restarted, DemoSettings.MSAA_2D)).is_equal(Viewport.MSAA_4X)
	assert_bool(_video(restarted, DemoSettings.VSYNC)).is_false()
	assert_float(other.scaling_3d_scale).is_equal(0.75)
	assert_int(other.msaa_2d).is_equal(Viewport.MSAA_4X)
	assert_int(Engine.max_fps).is_equal(144)
	assert_float(restarted.get_value(DemoSettings.AUDIO, DemoSettings.MASTER_VOLUME)).is_equal(0.25)
	assert_int((InputMap.action_get_events(&"attack_move")[0] as InputEventKey).physical_keycode).is_equal(KEY_G)


func test_reset_to_defaults_restores_video_audio_and_bindings_and_keeps_the_launcher_filter() -> void:
	var settings := _settings()
	settings.set_value(DemoSettings.VIDEO, DemoSettings.QUALITY, DemoSettings.QUALITY_HIGH)
	settings.set_value(DemoSettings.VIDEO, DemoSettings.MAX_FPS, 30)
	settings.set_value(DemoSettings.AUDIO, DemoSettings.MASTER_VOLUME, 0.1)
	settings.set_value(DemoSettings.DEMOS, DemoSettings.LAUNCHER_VARIANT, DemoCatalog.VARIANT_2D)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_G
	settings.rebind(&"attack_move", key)
	settings.reset_to_defaults()
	assert_str(_video(settings, DemoSettings.QUALITY)).is_equal(DemoSettings.QUALITY_MEDIUM)
	assert_int(_video(settings, DemoSettings.MAX_FPS)).is_equal(0)
	assert_int(_viewport.msaa_3d).is_equal(Viewport.MSAA_DISABLED)
	assert_float(settings.get_value(DemoSettings.AUDIO, DemoSettings.MASTER_VOLUME)).is_equal(1.0)
	assert_int((InputMap.action_get_events(&"attack_move")[0] as InputEventKey).physical_keycode).is_equal(KEY_A)
	assert_int(settings.get_value(DemoSettings.DEMOS, DemoSettings.LAUNCHER_VARIANT)).is_equal(DemoCatalog.VARIANT_2D)
	var restarted := _settings()
	assert_str(_video(restarted, DemoSettings.QUALITY)).is_equal(DemoSettings.QUALITY_MEDIUM)


# --- Settings screen ----------------------------------------------------------------------------------------


func _screen(settings: DemoSettings) -> SettingsScreen:
	var screen: SettingsScreen = auto_free(SettingsScreen.new())
	add_child(screen)
	screen.open(settings)
	return screen


func test_the_screen_shows_video_audio_and_controls_and_applies_a_change() -> void:
	var settings := _settings()
	var screen := _screen(settings)
	for key in [DemoSettings.QUALITY, DemoSettings.WINDOW_MODE, DemoSettings.VSYNC, DemoSettings.MAX_FPS,
			DemoSettings.RENDER_SCALE, DemoSettings.MSAA_2D, DemoSettings.MSAA_3D, DemoSettings.SHADOW_QUALITY,
			DemoSettings.SSAO, DemoSettings.MASTER_VOLUME]:
		assert_object(screen.control_for(key)).override_failure_message("no control for %s" % key).is_not_null()
	var quality := screen.control_for(DemoSettings.QUALITY) as OptionButton
	quality.select(0)
	quality.item_selected.emit(0)
	assert_str(_video(settings, DemoSettings.QUALITY)).is_equal(DemoSettings.QUALITY_LOW)
	assert_float(_viewport.scaling_3d_scale).is_equal(0.75)
	assert_float((screen.control_for(DemoSettings.RENDER_SCALE) as HSlider).value).is_equal(0.75)
	var msaa := screen.control_for(DemoSettings.MSAA_3D) as OptionButton
	msaa.select(2)
	msaa.item_selected.emit(2)
	assert_int(_viewport.msaa_3d).is_equal(Viewport.MSAA_4X)
	assert_int(quality.selected).is_equal(DemoSettings.QUALITIES.find(DemoSettings.QUALITY_CUSTOM))
	(screen.control_for(DemoSettings.MASTER_VOLUME) as HSlider).value = 0.5
	assert_float(settings.get_value(DemoSettings.AUDIO, DemoSettings.MASTER_VOLUME)).is_equal(0.5)
	assert_bool(FileAccess.file_exists(PATH)).is_true()


func test_the_controls_tab_rebinds_a_captured_key_and_esc_cancels() -> void:
	var settings := _settings()
	var screen := _screen(settings)
	var button := screen.binding_button(&"hold_position")
	assert_object(button).is_not_null()
	button.pressed.emit()
	assert_str(String(screen.capturing)).is_equal("hold_position")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_J
	key.pressed = true
	assert_bool(screen.capture(key)).is_true()
	assert_int((settings.store.get_binding(&"hold_position") as InputEventKey).physical_keycode).is_equal(KEY_J)
	assert_str(button.text).is_equal(settings.store.get_binding(&"hold_position").as_text())
	button.pressed.emit()
	var escape := InputEventKey.new()
	escape.physical_keycode = KEY_ESCAPE
	escape.pressed = true
	assert_bool(screen.capture(escape)).is_false()
	assert_int((settings.store.get_binding(&"hold_position") as InputEventKey).physical_keycode).is_equal(KEY_J)


func test_reset_to_defaults_on_the_screen_updates_its_controls() -> void:
	var settings := _settings()
	var screen := _screen(settings)
	settings.set_value(DemoSettings.VIDEO, DemoSettings.QUALITY, DemoSettings.QUALITY_HIGH)
	screen.refresh()
	var reset: Button = screen.find_children("Reset", "Button", true, false).filter(
		func(button: Button) -> bool: return button.text == "Reset to defaults")[0]
	reset.pressed.emit()
	assert_int((screen.control_for(DemoSettings.QUALITY) as OptionButton).selected).is_equal(DemoSettings.QUALITIES.find(DemoSettings.QUALITY_MEDIUM))
	assert_bool((screen.control_for(DemoSettings.SSAO) as CheckButton).button_pressed).is_false()


func test_esc_closes_the_screen() -> void:
	var screen := _screen(_settings())
	var cancel := InputEventAction.new()
	cancel.action = &"ui_cancel"
	cancel.pressed = true
	var closed := []
	screen.closed.connect(func() -> void: closed.append(true))
	screen._input(cancel)
	assert_bool(screen.is_open()).is_false()
	assert_array(closed).is_equal([true])


func test_a_script_run_keeps_the_engine_defaults_instead_of_the_saved_settings() -> void:
	# The test runner is a --script run, like the benchmark runner and the thumbnail capture.
	assert_object(get_tree().get_script()).is_not_null()
	assert_bool(DemoShell.loads_saved_settings()).is_false()
	assert_float(get_tree().root.scaling_3d_scale).is_equal(1.0)
	assert_int(get_tree().root.positional_shadow_atlas_size).is_equal(
		int(ProjectSettings.get_setting("rendering/lights_and_shadows/positional_shadow/atlas_size", 4096)))


func test_a_failed_save_keeps_the_change_and_the_screen_says_so() -> void:
	var settings := DemoSettings.new(_viewport, "user://no_such_folder_489/settings.cfg")
	settings.load_settings()
	var screen := _screen(settings)
	assert_bool(settings.set_value(DemoSettings.VIDEO, DemoSettings.MAX_FPS, 60)).is_true()
	assert_int(Engine.max_fps).is_equal(60)
	assert_int(settings.last_save_error).is_not_equal(OK)
	assert_str(screen.status_text()).contains("Could not save")
	# A later save that works clears the message.
	settings.store.path = PATH
	settings.set_value(DemoSettings.VIDEO, DemoSettings.MAX_FPS, 30)
	assert_int(settings.last_save_error).is_equal(OK)
	assert_str(screen.status_text()).is_empty()


func test_the_screen_keeps_reset_and_close_on_screen_in_a_short_window() -> void:
	var screen: SettingsScreen = auto_free(SettingsScreen.new())
	screen.set_anchors_preset(Control.PRESET_TOP_LEFT)
	add_child(screen)
	screen.size = Vector2(900, 480)
	screen.open(_settings())
	for i in 3:
		await await_idle_frame()
	for button in screen.find_children("*", "Button", true, false):
		if button.text in ["Reset to defaults", "Close"]:
			assert_bool(screen.get_global_rect().encloses(button.get_global_rect())).override_failure_message(
				"%s at %s is outside %s" % [button.text, button.get_global_rect(), screen.get_global_rect()]).is_true()
