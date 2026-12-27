extends CanvasLayer
## The demos' shell (#489), the `DemoShell` autoload of the demo project only (nothing in addons/ uses
## it): a small ☰ Menu button in the bottom-right corner of every demo scene, also one run directly (F6),
## hidden in the launcher and when there is no current scene (a test runner or a tool script). Esc, the
## Start button or the menu button opens a pause panel (Resume, Settings, Back to demos, Quit) and
## pauses the scene tree. It also owns the demos' settings
## (DemoSettings, loaded at startup when no --script runs) and the Settings screen, and keeps the launcher's page, filter and
## focus while a demo runs so that Back to demos returns to the same card.

signal menu_toggled(open: bool)

const LAUNCHER := "res://demo/launcher.tscn"
const THEME := preload("res://demo/common/theme/demo_theme.tres")

var settings: DemoSettings
## The launcher's view while a demo runs: "page", "category", "query" and "focus" (the entry path).
var launcher_state: Dictionary = {}
## The variant last played (2 or 3): it has the focus in the details panel.
var last_variant := 3

var _root: Control
var _menu_button: Button
var _pause: Control
var _pause_title: Label
var _resume: Button
var _settings_screen: SettingsScreen
## Whether the current scene is a demo: not the launcher, and not none (a test runner, a tool script).
var _in_demo := false
var _focus_before_settings: Control


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	settings = DemoSettings.new(get_tree().root)
	if loads_saved_settings():
		settings.load_settings()
	_build()
	get_tree().scene_changed.connect(_on_scene_changed)
	_on_scene_changed.call_deferred()


## Whether the player's saved settings apply: only when the project runs its scenes. Under `--script`
## (benchmarks, the test runner, tools/demo/capture-thumbnails.gd) the engine keeps its project defaults,
## so that a render scale or shadow atlas chosen in the Settings screen cannot change their results.
func loads_saved_settings() -> bool:
	return get_tree().get_script() == null


## Uses another settings store (tests use one with their own file); returns the one it replaces.
func use_settings(demo_settings: DemoSettings) -> DemoSettings:
	var previous := settings
	settings = demo_settings
	return previous


## Opens the demo `entry` in `dimension` (2 or 3), keeping the launcher's `state` for Back to demos.
func launch(entry: DemoEntry, dimension: int, state: Dictionary = {}) -> Error:
	var path := entry.scene_for(dimension)
	if path.is_empty():
		push_error("DemoShell: %s has no %dD scene" % [entry.title, dimension])
		return ERR_DOES_NOT_EXIST
	remember(entry, dimension, state)
	return get_tree().change_scene_to_file(path)


## Keeps the launcher's `state` with `entry` as the card to focus, and `dimension` as the last variant.
func remember(entry: DemoEntry, dimension: int, state: Dictionary) -> void:
	launcher_state = state.duplicate()
	launcher_state["focus"] = entry.resource_path
	last_variant = dimension


## Goes back to the launcher, on the page and filter it had, with the demo shown focused.
func back_to_demos() -> Error:
	close_menu()
	var scene := get_tree().current_scene
	if scene != null:
		focus_scene(scene.scene_file_path)
	return get_tree().change_scene_to_file(LAUNCHER)


## Makes the entry with the scene at `path` the card the launcher focuses (a scene run directly with F6
## has no remembered card). Returns whether an entry has that scene.
func focus_scene(path: String) -> bool:
	if path.is_empty():
		return false
	for entry in DemoCatalog.discover():
		if entry.scenes().has(path):
			launcher_state["focus"] = entry.resource_path
			return true
	return false


func open_menu() -> void:
	if not _in_demo or _pause.visible:
		return
	_pause_title.text = _current_title()
	_pause.visible = true
	get_tree().paused = true
	_resume.grab_focus()
	menu_toggled.emit(true)


## Closes the pause panel (and the Settings screen) and resumes the scene tree.
func close_menu() -> void:
	_settings_screen.close()
	if not _pause.visible:
		return
	_pause.visible = false
	get_tree().paused = false
	menu_toggled.emit(false)


func is_menu_open() -> bool:
	return _pause.visible


func is_menu_button_visible() -> bool:
	return _menu_button.visible


func open_settings() -> void:
	var focused := get_viewport().gui_get_focus_owner()
	_focus_before_settings = focused
	_settings_screen.open(settings)


func close_settings() -> void:
	_settings_screen.close()


func is_settings_open() -> bool:
	return _settings_screen.is_open()


func settings_screen() -> SettingsScreen:
	return _settings_screen


func quit() -> void:
	get_tree().paused = false
	get_tree().quit()


## Unhandled input, so that the demo uses Esc first (cancel targeting, cancel a placement): the menu
## opens only when nothing in the scene used the key.
func _unhandled_input(event: InputEvent) -> void:
	if not _in_demo or _settings_screen.is_open():
		return
	var start: bool = event is InputEventJoypadButton and event.pressed and (event as InputEventJoypadButton).button_index == JOY_BUTTON_START
	if event.is_action_pressed("ui_cancel") or start:
		if _pause.visible:
			close_menu()
		else:
			open_menu()
		get_viewport().set_input_as_handled()


func _on_scene_changed() -> void:
	var scene := get_tree().current_scene
	_in_demo = scene != null and scene.scene_file_path != LAUNCHER
	_menu_button.visible = _in_demo
	if not _in_demo:
		close_menu()
	settings.apply_to_scene()


func _current_title() -> String:
	var scene := get_tree().current_scene
	if scene == null:
		return "Demo"
	for entry in DemoCatalog.discover():
		if entry.scene_2d == scene.scene_file_path:
			return "%s · 2D" % entry.title
		if entry.scene_3d == scene.scene_file_path:
			return "%s · 3D" % entry.title
	return scene.name


func _on_settings_closed() -> void:
	if _pause.visible:
		_resume.grab_focus()
	elif is_instance_valid(_focus_before_settings) and _focus_before_settings.is_visible_in_tree():
		_focus_before_settings.grab_focus()
	_focus_before_settings = null


func _build() -> void:
	_root = Control.new()
	_root.name = "Root"
	_root.theme = THEME
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	_menu_button = Button.new()
	_menu_button.name = "MenuButton"
	_menu_button.text = "Menu"
	_menu_button.icon = DemoGlyphs.texture(DemoGlyphs.MENU, 18)
	_menu_button.tooltip_text = "Pause menu (Esc)"
	_menu_button.focus_mode = Control.FOCUS_NONE
	_menu_button.modulate.a = 0.6
	_menu_button.mouse_entered.connect(func() -> void: _menu_button.modulate.a = 1.0)
	_menu_button.mouse_exited.connect(func() -> void: _menu_button.modulate.a = 0.6)
	_menu_button.pressed.connect(open_menu)
	_root.add_child(_menu_button)
	_menu_button.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	_menu_button.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_menu_button.grow_vertical = Control.GROW_DIRECTION_BEGIN

	_pause = Control.new()
	_pause.name = "Pause"
	_pause.visible = false
	_pause.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(_pause)
	var backdrop := Panel.new()
	backdrop.theme_type_variation = &"Backdrop"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pause.add_child(backdrop)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pause.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(380, 0)
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	panel.add_child(column)
	var heading := Label.new()
	heading.text = "Paused"
	heading.theme_type_variation = &"HeaderMedium"
	column.add_child(heading)
	_pause_title = Label.new()
	_pause_title.theme_type_variation = &"MutedLabel"
	column.add_child(_pause_title)
	var buttons: Array[Button] = []
	for item in [["Resume", close_menu], ["Settings", open_settings], ["BackToDemos", back_to_demos], ["Quit", quit]]:
		var button := Button.new()
		button.name = item[0]
		button.text = "Back to demos" if item[0] == "BackToDemos" else item[0]
		button.custom_minimum_size = Vector2(0, 48)
		button.pressed.connect(item[1])
		column.add_child(button)
		buttons.append(button)
	_resume = buttons[0]
	for i in buttons.size():
		buttons[i].focus_neighbor_top = buttons[i].get_path_to(buttons[(i - 1 + buttons.size()) % buttons.size()])
		buttons[i].focus_neighbor_bottom = buttons[i].get_path_to(buttons[(i + 1) % buttons.size()])

	_settings_screen = SettingsScreen.new()
	_settings_screen.closed.connect(_on_settings_closed)
	_root.add_child(_settings_screen)
