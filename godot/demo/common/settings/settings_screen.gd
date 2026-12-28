class_name SettingsScreen
extends Control
## The demos' Settings screen (#489), opened from the launcher header and from the pause panel: video,
## audio and key bindings through DemoSettings (CohorsSettings, #418). Changes apply and save at once;
## Reset to defaults puts everything back. Esc closes it (or cancels a key capture).

signal closed

const WINDOW_MODES: Array[int] = [DisplayServer.WINDOW_MODE_WINDOWED, DisplayServer.WINDOW_MODE_MAXIMIZED,
	DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN]
const WINDOW_MODE_NAMES: Array[String] = ["Windowed", "Maximized", "Fullscreen", "Exclusive fullscreen"]
const QUALITY_NAMES: Array[String] = ["Low", "Medium", "High", "Custom"]
const MSAA_NAMES: Array[String] = ["Off", "2x", "4x", "8x"]
const SHADOW_NAMES: Array[String] = ["Low", "Medium", "High"]

var settings: DemoSettings
## The action waiting for a key or mouse button, or empty.
var capturing: StringName = &""

var _controls: Dictionary = {}
var _binding_buttons: Dictionary = {}
var _conflict_labels: Dictionary = {}
var _tabs: TabContainer
var _bindings: VBoxContainer
var _close: Button
var _refreshing := false
var _panel: PanelContainer
var _status: Label


func _init() -> void:
	name = "Settings"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var backdrop := Panel.new()
	backdrop.theme_type_variation = &"Backdrop"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	_panel = PanelContainer.new()
	center.add_child(_panel)
	var panel := _panel
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	panel.add_child(column)
	var heading := Label.new()
	heading.text = "Settings"
	heading.theme_type_variation = &"HeaderMedium"
	column.add_child(heading)
	_tabs = TabContainer.new()
	_tabs.name = "Tabs"
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_tabs)
	_tabs.add_child(_video_tab())
	_tabs.add_child(_audio_tab())
	_tabs.add_child(_controls_tab())
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 12)
	_status = Label.new()
	_status.name = "Status"
	_status.theme_type_variation = &"HeaderSmall"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.visible = false
	column.add_child(_status)
	column.add_child(buttons)
	var reset := Button.new()
	reset.name = "Reset"
	reset.text = "Reset to defaults"
	reset.pressed.connect(reset_to_defaults)
	buttons.add_child(reset)
	_close = Button.new()
	_close.name = "Close"
	_close.text = "Close"
	_close.pressed.connect(close)
	buttons.add_child(_close)
	resized.connect(func() -> void: fit(size))
	fit(Vector2(1920, 1080))


## Sizes the panel to an `area` (the window): at most 760 x 620, and smaller in a shorter or narrower
## window, where each tab scrolls, so that Reset to defaults and Close stay on screen.
func fit(area: Vector2) -> void:
	_panel.custom_minimum_size = Vector2(clampf(area.x - 48.0, 360.0, 760.0), clampf(area.y - 48.0, 280.0, 620.0))


## The message shown after a save failed, or "" when the last save worked.
func status_text() -> String:
	return _status.text if _status.visible else ""


## Shows the screen for `demo_settings` and focuses its first control.
func open(demo_settings: DemoSettings) -> void:
	if settings != demo_settings:
		if settings != null and settings.store.setting_changed.is_connected(_on_setting_changed):
			settings.store.setting_changed.disconnect(_on_setting_changed)
			settings.store.binding_changed.disconnect(_on_binding_changed)
			settings.save_finished.disconnect(_on_save_finished)
		settings = demo_settings
		settings.store.setting_changed.connect(_on_setting_changed)
		settings.store.binding_changed.connect(_on_binding_changed)
		settings.save_finished.connect(_on_save_finished)
		_build_bindings()
	refresh()
	visible = true
	_tabs.current_tab = 0
	(_controls[DemoSettings.QUALITY] as Control).grab_focus.call_deferred()


func close() -> void:
	capturing = &""
	if not visible:
		return
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


func reset_to_defaults() -> void:
	capturing = &""
	settings.reset_to_defaults()
	refresh()


## The control that edits `key` (an OptionButton, CheckButton or HSlider), for tests.
func control_for(key: String) -> Control:
	return _controls.get(key)


func binding_button(action: StringName) -> Button:
	return _binding_buttons.get(action)


## Waits for the next key or mouse button press and binds `action` to it.
func start_capture(action: StringName) -> void:
	capturing = action
	(_binding_buttons[action] as Button).text = "Press a key… (Esc cancels)"


## Ends a key capture with `event`: binds it unless it is Escape (cancel). Returns whether it bound.
func capture(event: InputEvent) -> bool:
	if capturing.is_empty():
		return false
	var action := capturing
	capturing = &""
	var cancelled := event is InputEventKey and (event as InputEventKey).physical_keycode == KEY_ESCAPE
	var bound := not cancelled and settings.rebind(action, event)
	_refresh_binding(action)
	return bound


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if not capturing.is_empty():
		var press: bool = (event is InputEventKey and event.pressed and not event.echo) or (event is InputEventMouseButton and event.pressed)
		if press:
			capture(event)
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


func refresh() -> void:
	if settings == null:
		return
	_refreshing = true
	var video := DemoSettings.VIDEO
	(_controls[DemoSettings.QUALITY] as OptionButton).select(DemoSettings.QUALITIES.find(settings.get_value(video, DemoSettings.QUALITY)))
	(_controls[DemoSettings.WINDOW_MODE] as OptionButton).select(maxi(0, WINDOW_MODES.find(settings.get_value(video, DemoSettings.WINDOW_MODE))))
	(_controls[DemoSettings.VSYNC] as CheckButton).set_pressed_no_signal(settings.get_value(video, DemoSettings.VSYNC))
	var fps: int = settings.get_value(video, DemoSettings.MAX_FPS)
	var fps_option := _controls[DemoSettings.MAX_FPS] as OptionButton
	var fps_index := -1
	for i in fps_option.item_count:
		if fps_option.get_item_id(i) == fps:
			fps_index = i
	if fps_index < 0:
		fps_option.add_item(str(fps), fps)
		fps_index = fps_option.item_count - 1
	fps_option.select(fps_index)
	_set_slider(DemoSettings.RENDER_SCALE, settings.get_value(video, DemoSettings.RENDER_SCALE))
	(_controls[DemoSettings.MSAA_2D] as OptionButton).select(settings.get_value(video, DemoSettings.MSAA_2D))
	(_controls[DemoSettings.MSAA_3D] as OptionButton).select(settings.get_value(video, DemoSettings.MSAA_3D))
	(_controls[DemoSettings.SHADOW_QUALITY] as OptionButton).select(settings.get_value(video, DemoSettings.SHADOW_QUALITY))
	(_controls[DemoSettings.SSAO] as CheckButton).set_pressed_no_signal(settings.get_value(video, DemoSettings.SSAO))
	_set_slider(DemoSettings.MASTER_VOLUME, settings.get_value(DemoSettings.AUDIO, DemoSettings.MASTER_VOLUME))
	for action: StringName in _binding_buttons:
		_refresh_binding(action)
	_refreshing = false


# --- Building -------------------------------------------------------------------------------------------


func _video_tab() -> Control:
	var grid := _tab_grid("Video")
	_option(grid, DemoSettings.QUALITY, "Quality preset", QUALITY_NAMES,
		func(index: int) -> void: _change(DemoSettings.VIDEO, DemoSettings.QUALITY, DemoSettings.QUALITIES[index]))
	_option(grid, DemoSettings.WINDOW_MODE, "Window mode", WINDOW_MODE_NAMES,
		func(index: int) -> void: _change(DemoSettings.VIDEO, DemoSettings.WINDOW_MODE, WINDOW_MODES[index]))
	_check(grid, DemoSettings.VSYNC, "VSync")
	var fps_names: Array[String] = []
	for fps in DemoSettings.MAX_FPS_CHOICES:
		fps_names.append("Unlimited" if fps == 0 else str(fps))
	var fps_option := _option(grid, DemoSettings.MAX_FPS, "Max FPS", fps_names, Callable())
	for i in DemoSettings.MAX_FPS_CHOICES.size():
		fps_option.set_item_id(i, DemoSettings.MAX_FPS_CHOICES[i])
	fps_option.item_selected.connect(func(index: int) -> void:
		_change(DemoSettings.VIDEO, DemoSettings.MAX_FPS, fps_option.get_item_id(index)))
	_slider(grid, DemoSettings.VIDEO, DemoSettings.RENDER_SCALE, "3D render scale", 0.5, 2.0, 0.05, "%d %%", 100.0)
	_option(grid, DemoSettings.MSAA_2D, "MSAA 2D", MSAA_NAMES,
		func(index: int) -> void: _change(DemoSettings.VIDEO, DemoSettings.MSAA_2D, index))
	_option(grid, DemoSettings.MSAA_3D, "MSAA 3D", MSAA_NAMES,
		func(index: int) -> void: _change(DemoSettings.VIDEO, DemoSettings.MSAA_3D, index))
	_option(grid, DemoSettings.SHADOW_QUALITY, "Shadow quality", SHADOW_NAMES,
		func(index: int) -> void: _change(DemoSettings.VIDEO, DemoSettings.SHADOW_QUALITY, index))
	_check(grid, DemoSettings.SSAO, "SSAO")
	return grid.get_parent().get_parent()


func _audio_tab() -> Control:
	var grid := _tab_grid("Audio")
	_slider(grid, DemoSettings.AUDIO, DemoSettings.MASTER_VOLUME, "Master volume", 0.0, 1.0, 0.05, "%d %%", 100.0)
	return grid.get_parent().get_parent()


func _controls_tab() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "Controls"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_bindings = VBoxContainer.new()
	_bindings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bindings.add_theme_constant_override("separation", 6)
	scroll.add_child(_bindings)
	return scroll


func _build_bindings() -> void:
	for child in _bindings.get_children():
		child.free()
	_binding_buttons.clear()
	_conflict_labels.clear()
	for action in settings.store.get_rebindable_actions():
		var row := HBoxContainer.new()
		row.name = String(action)
		var label := Label.new()
		label.text = String(action).capitalize()
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var conflict := Label.new()
		conflict.theme_type_variation = &"HeaderSmall"
		conflict.add_theme_font_size_override("font_size", 14)
		row.add_child(conflict)
		var button := Button.new()
		button.name = "Binding"
		button.custom_minimum_size = Vector2(240, 0)
		button.pressed.connect(start_capture.bind(action))
		row.add_child(button)
		var reset := Button.new()
		reset.name = "Reset"
		reset.text = "Reset"
		reset.pressed.connect(func() -> void:
			settings.store.reset(action)
			settings.save())
		row.add_child(reset)
		_bindings.add_child(row)
		_binding_buttons[action] = button
		_conflict_labels[action] = conflict


func _tab_grid(tab_name: String) -> GridContainer:
	var scroll := ScrollContainer.new()
	scroll.name = tab_name
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(margin)
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 10)
	margin.add_child(grid)
	return grid


func _row_label(grid: GridContainer, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(220, 0)
	grid.add_child(label)


func _option(grid: GridContainer, key: String, text: String, items: Array[String], on_selected: Callable) -> OptionButton:
	_row_label(grid, text)
	var option := OptionButton.new()
	option.name = key
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for item in items:
		option.add_item(item)
	if on_selected.is_valid():
		option.item_selected.connect(on_selected)
	grid.add_child(option)
	_controls[key] = option
	return option


func _check(grid: GridContainer, key: String, text: String) -> void:
	_row_label(grid, text)
	var check := CheckButton.new()
	check.name = key
	check.toggled.connect(func(on: bool) -> void: _change(DemoSettings.VIDEO, key, on))
	grid.add_child(check)
	_controls[key] = check


func _slider(grid: GridContainer, section: String, key: String, text: String, low: float, high: float, step: float, format: String, factor: float) -> void:
	_row_label(grid, text)
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var slider := HSlider.new()
	slider.name = key
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var value_label := Label.new()
	value_label.custom_minimum_size = Vector2(72, 0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	slider.value_changed.connect(func(value: float) -> void:
		value_label.text = format % roundi(value * factor)
		_change(section, key, value))
	slider.set_meta(&"value_label", value_label)
	slider.set_meta(&"format", format)
	slider.set_meta(&"factor", factor)
	row.add_child(slider)
	row.add_child(value_label)
	grid.add_child(row)
	_controls[key] = slider


func _set_slider(key: String, value: float) -> void:
	var slider := _controls[key] as HSlider
	slider.set_value_no_signal(value)
	(slider.get_meta(&"value_label") as Label).text = String(slider.get_meta(&"format")) % roundi(value * float(slider.get_meta(&"factor")))


func _change(section: String, key: String, value: Variant) -> void:
	if _refreshing or settings == null:
		return
	settings.set_value(section, key, value)
	refresh()


func _refresh_binding(action: StringName) -> void:
	var button := _binding_buttons.get(action) as Button
	if button == null:
		return
	var binding := settings.store.get_binding(action)
	button.text = "—" if binding == null else binding.as_text()
	var others := settings.store.conflicts(action)
	var label := _conflict_labels[action] as Label
	label.text = "" if others.is_empty() else "also: " + ", ".join(PackedStringArray(others.map(func(other: StringName) -> String: return String(other).capitalize())))


func _on_setting_changed(_section: String, _key: String, _value: Variant) -> void:
	if visible and not _refreshing:
		refresh.call_deferred()


func _on_binding_changed(action: StringName) -> void:
	if action == capturing:
		return
	if _binding_buttons.has(action):
		_refresh_binding(action)
	# A rebind can add or clear a conflict on another action.
	for other: StringName in _binding_buttons:
		if other != action:
			_refresh_binding(other)


func _on_save_finished(error: Error) -> void:
	_status.visible = error != OK
	if error != OK:
		_status.text = "Could not save the settings to %s (%s). The change applies until you quit; check that the folder is writable, then change a value again to retry." % [settings.store.path, error_string(error)]
