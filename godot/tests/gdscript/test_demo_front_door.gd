extends GdUnitTestSuite
## #489: the demo launcher's cards and pages, its filters, the details panel, the DemoShell pause menu
## and Back to demos. Each test gives DemoShell a settings store with its own file and restores the
## shell's state, the pause and the current scene.

const LAUNCHER := "res://demo/launcher.tscn"
const SETTINGS_PATH := "user://test_demo_front_door.cfg"
const FULL_HD := Vector2(1920, 1080)
const LAUNCHER_SCRIPT := preload("res://demo/common/launcher/launcher.gd")

var _previous_settings: DemoSettings
var _previous_state: Dictionary
var _previous_variant: int
var _previous_scene: Node
var _demo: Node


func before_test() -> void:
	_delete_settings()
	_previous_settings = DemoShell.use_settings(DemoSettings.new(auto_free(SubViewport.new()), SETTINGS_PATH))
	_previous_state = DemoShell.launcher_state
	_previous_variant = DemoShell.last_variant
	DemoShell.launcher_state = {}
	_previous_scene = get_tree().current_scene


func after_test() -> void:
	DemoShell.close_menu()
	get_tree().paused = false
	if is_instance_valid(_demo):
		get_tree().current_scene = _previous_scene
		_demo.free()
		DemoShell._on_scene_changed()
	DemoShell.use_settings(_previous_settings)
	DemoShell.launcher_state = _previous_state
	DemoShell.last_variant = _previous_variant
	_delete_settings()


func _delete_settings() -> void:
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS_PATH))


## Makes a demo scene the current scene, as when the launcher or F6 opens it.
func _enter_demo(path := "res://demo/formation/formation_layout_2d.tscn") -> void:
	_demo = load(path).instantiate()
	get_tree().root.add_child(_demo)
	get_tree().current_scene = _demo
	DemoShell._on_scene_changed()


func _leave_demo() -> void:
	get_tree().current_scene = _previous_scene
	_demo.free()
	DemoShell._on_scene_changed()


func _launcher(area := FULL_HD) -> Control:
	var launcher: Control = auto_free(load(LAUNCHER).instantiate())
	# Not anchored to the suite's viewport, so that the size given is the one the launcher lays out for.
	launcher.set_anchors_preset(Control.PRESET_TOP_LEFT)
	launcher.size = area
	add_child(launcher)
	await await_idle_frame()
	return launcher


func _entry(title: String) -> DemoEntry:
	for entry in DemoCatalog.discover():
		if entry.title == title:
			return entry
	return null


func _titles(entries: Array) -> Array:
	return entries.map(func(entry: DemoEntry) -> String: return entry.title)


## Every card of every page, in order.
func _all_cards(launcher: Control) -> Array:
	var found := []
	for page in launcher.page_count():
		launcher.set_page(page)
		found.append_array(launcher.cards())
	return found


# --- Cards and pages ----------------------------------------------------------------------------------------


func test_the_launcher_builds_one_card_per_discovered_entry() -> void:
	var launcher := await _launcher()
	var entries := DemoCatalog.discover()
	var titles := _all_cards(launcher).map(func(card: DemoCard) -> String: return card.entry.title)
	assert_int(titles.size()).is_equal(entries.size())
	assert_array(titles).contains_exactly_in_any_order(_titles(entries))


func test_cards_group_by_category_in_chip_order() -> void:
	var launcher := await _launcher()
	var order := DemoCatalog.CATEGORIES.keys()
	var last := -1
	for entry: DemoEntry in launcher.visible_entries():
		var index := order.find(entry.category)
		assert_int(index).is_greater_equal(last)
		last = index


func test_a_card_shows_title_summary_and_a_badge_per_variant() -> void:
	var launcher := await _launcher()
	for card: DemoCard in _all_cards(launcher):
		assert_str((card.find_child("Title", true, false) as Label).text).is_equal(card.entry.title)
		assert_str((card.find_child("Summary", true, false) as Label).text).is_equal(card.entry.summary)
		var expected := PackedStringArray()
		for dimension in [2, 3]:
			if card.entry.has_variant(dimension):
				expected.append("%dD" % dimension)
		assert_array(card.badges()).is_equal(expected)


func test_1080p_shows_three_by_three_cards_and_the_page_count_follows_the_demos() -> void:
	var launcher := await _launcher()
	var count := DemoCatalog.discover().size()
	assert_int(launcher.columns()).is_equal(3)
	assert_int(launcher.page_size()).is_equal(9)
	assert_int(launcher.page_count()).is_equal(ceili(count / 9.0))
	assert_int(launcher.cards().size()).is_equal(9)
	launcher.set_page(launcher.page_count() - 1)
	assert_int(launcher.cards().size()).is_equal(count - 9 * (launcher.page_count() - 1))


func test_the_columns_follow_the_window_width() -> void:
	assert_int(LAUNCHER_SCRIPT.layout_for(Vector2(1280, 720)).x).is_equal(2)
	assert_int(LAUNCHER_SCRIPT.layout_for(FULL_HD).x).is_equal(3)
	assert_int(LAUNCHER_SCRIPT.layout_for(Vector2(2560, 1440)).x).is_equal(4)
	assert_that(LAUNCHER_SCRIPT.layout_for(Vector2(640, 480))).is_equal(Vector2i(1, 1))


func test_a_narrow_window_makes_more_pages() -> void:
	var launcher := await _launcher(Vector2(1280, 720))
	var count := DemoCatalog.discover().size()
	assert_int(launcher.page_count()).is_equal(ceili(float(count) / launcher.page_size()))
	assert_int(launcher.page_count()).is_greater(3)


func test_page_keys_and_shoulder_buttons_change_the_page() -> void:
	var launcher := await _launcher()
	var key := InputEventKey.new()
	key.keycode = KEY_PAGEDOWN
	key.pressed = true
	launcher._unhandled_input(key)
	assert_int(launcher.page).is_equal(1)
	var shoulder := InputEventJoypadButton.new()
	shoulder.button_index = JOY_BUTTON_RIGHT_SHOULDER
	shoulder.pressed = true
	launcher._unhandled_input(shoulder)
	assert_int(launcher.page).is_equal(2)
	launcher._unhandled_input(shoulder)
	assert_int(launcher.page).is_equal(launcher.page_count() - 1)
	key.keycode = KEY_PAGEUP
	launcher._unhandled_input(key)
	assert_int(launcher.page).is_equal(1)
	assert_object(launcher.get_viewport().gui_get_focus_owner()).is_equal(launcher.cards()[0])


func test_the_badges_stay_inside_a_card_with_a_three_line_summary() -> void:
	var launcher := await _launcher()
	var longest: DemoCard = null
	for card: DemoCard in _all_cards(launcher):
		if longest == null or card.entry.summary.length() > longest.entry.summary.length():
			longest = card
	launcher.set_query(longest.entry.title)
	await await_idle_frame()
	var card: DemoCard = launcher.cards()[0]
	# The card as wide as a 1080p column, with a summary of three lines or more.
	var probe := DemoEntry.new()
	probe.title = card.entry.title
	probe.summary = " ".join(PackedStringArray([card.entry.summary, card.entry.summary, card.entry.summary]))
	probe.scene_2d = card.entry.scene_2d
	probe.scene_3d = card.entry.scene_3d
	var tall := DemoCard.new(probe)
	launcher.find_child("Grid", true, false).add_child(tall)
	await await_idle_frame()
	await await_idle_frame()
	var summary := tall.find_child("Summary", true, false) as Label
	assert_int(summary.get_visible_line_count()).is_equal(3)
	var badges := tall.find_child("Badges", true, false) as Control
	var inside := tall.get_global_rect().end.y
	assert_float(badges.get_global_rect().end.y).override_failure_message(
		"the badges end at %.0f, the card at %.0f" % [badges.get_global_rect().end.y, inside]).is_less_equal(inside - 4)


# --- Filters ------------------------------------------------------------------------------------------------


func test_the_2d_filter_hides_demos_without_a_2d_scene_and_the_pages_follow() -> void:
	var launcher := await _launcher()
	launcher.set_variant(DemoCatalog.VARIANT_2D)
	var shown: Array = launcher.visible_entries()
	var with_2d := DemoCatalog.discover().filter(func(entry: DemoEntry) -> bool: return not entry.scene_2d.is_empty())
	assert_int(shown.size()).is_equal(with_2d.size())
	assert_array(_titles(shown)).not_contains(["Path scatter", "Area scatter"])
	assert_int(launcher.page_count()).is_equal(ceili(shown.size() / 9.0))
	launcher.set_variant(DemoCatalog.VARIANT_3D)
	assert_array(_titles(launcher.visible_entries())).contains(["Path scatter", "Area scatter"])


func test_the_variant_choice_is_kept_in_the_settings() -> void:
	var launcher := await _launcher()
	launcher.set_variant(DemoCatalog.VARIANT_3D)
	var reloaded := DemoSettings.new(auto_free(SubViewport.new()), SETTINGS_PATH)
	reloaded.load_settings()
	assert_int(reloaded.get_value(DemoSettings.DEMOS, DemoSettings.LAUNCHER_VARIANT)).is_equal(DemoCatalog.VARIANT_3D)
	launcher.free()
	var next := await _launcher()
	assert_int(next.variant).is_equal(DemoCatalog.VARIANT_3D)
	assert_bool((next.get_node("%Variant3D") as Button).button_pressed).is_true()


func test_search_matches_title_summary_and_tags() -> void:
	var launcher := await _launcher()
	launcher.set_query("scatter")
	assert_array(_titles(launcher.visible_entries())).contains_exactly_in_any_order(["Path scatter", "Area scatter"])
	launcher.set_query("fog of war")
	assert_array(_titles(launcher.visible_entries())).contains_exactly(["Vision overlay"])
	launcher.set_query("no demo has this")
	assert_array(launcher.visible_entries()).is_empty()
	assert_int(launcher.page_count()).is_equal(1)
	assert_bool((launcher.get_node("%Empty") as Label).visible).is_true()


func test_a_category_chip_narrows_the_cards() -> void:
	var launcher := await _launcher()
	(launcher.get_node("%Chips/combat") as Button).pressed.emit()
	var shown: Array = launcher.visible_entries()
	assert_array(shown).is_not_empty()
	for entry: DemoEntry in shown:
		assert_str(String(entry.category)).is_equal("combat")
	(launcher.get_node("%Chips/All") as Button).pressed.emit()
	assert_int(launcher.visible_entries().size()).is_equal(DemoCatalog.discover().size())


func test_filter_and_search_combine() -> void:
	var entries := DemoCatalog.discover()
	var found := DemoCatalog.filter(entries, DemoCatalog.VARIANT_2D, "scatter", &"")
	assert_array(found).is_empty()
	found = DemoCatalog.filter(entries, DemoCatalog.VARIANT_ALL, "unit", &"movement")
	for entry in found:
		assert_str(String(entry.category)).is_equal("movement")


# --- Missing thumbnail --------------------------------------------------------------------------------------


func test_a_demo_without_a_thumbnail_gets_a_card_with_a_placeholder() -> void:
	var entry := DemoEntry.new()
	entry.title = "No picture"
	entry.scene_3d = "res://demo/path_scatter/path_scatter_3d.tscn"
	var card: DemoCard = auto_free(DemoCard.new(entry))
	var found := card.find_children("*", "DemoThumbnail", true, false)
	assert_int(found.size()).is_equal(1)
	var image: DemoThumbnail = found[0]
	assert_bool(image.is_placeholder()).is_true()
	entry.thumbnail = ImageTexture.create_from_image(Image.create_empty(16, 9, false, Image.FORMAT_RGBA8))
	assert_bool(image.is_placeholder()).is_false()


# --- Details panel ------------------------------------------------------------------------------------------


func test_a_card_opens_the_details_with_the_description_and_only_the_variants_it_has() -> void:
	var launcher := await _launcher()
	launcher.set_query("path scatter")
	var card: DemoCard = launcher.cards()[0]
	card.pressed.emit()
	var details: DemoDetails = launcher.details()
	assert_bool(details.is_open()).is_true()
	assert_str((details.find_child("Description", true, false) as Label).text).is_equal(card.entry.description)
	assert_str((details.find_child("WhatToTry", true, false) as Label).text).is_equal(card.entry.controls)
	assert_bool(details.play_button(2).visible).is_false()
	assert_bool(details.play_button(3).visible).is_true()
	details.close()
	var both := _entry("Movement")
	launcher.open_details(both)
	assert_bool(details.play_button(2).visible).is_true()
	assert_bool(details.play_button(3).visible).is_true()


func test_the_last_variant_played_has_the_focus() -> void:
	var launcher := await _launcher()
	var details: DemoDetails = launcher.details()
	DemoShell.last_variant = 2
	launcher.open_details(_entry("Movement"))
	assert_object(launcher.get_viewport().gui_get_focus_owner()).is_equal(details.play_button(2))
	details.close()
	# A demo without the last variant focuses the one it has.
	launcher.open_details(_entry("Path scatter"))
	assert_object(launcher.get_viewport().gui_get_focus_owner()).is_equal(details.play_button(3))


func test_esc_closes_the_details_and_enter_plays() -> void:
	var launcher := await _launcher()
	var details: DemoDetails = launcher.details()
	var entry := _entry("Movement")
	launcher.open_details(entry)
	var cancel := InputEventAction.new()
	cancel.action = &"ui_cancel"
	cancel.pressed = true
	details._input(cancel)
	assert_bool(details.is_open()).is_false()
	launcher.open_details(entry)
	var played := []
	# Record the request instead of changing the scene.
	details.play_requested.disconnect(launcher.play)
	details.play_requested.connect(func(demo: DemoEntry, dimension: int) -> void: played.append([demo, dimension]))
	launcher.get_viewport().gui_release_focus()
	var accept := InputEventAction.new()
	accept.action = &"ui_accept"
	accept.pressed = true
	details._input(accept)
	assert_array(played).is_equal([[entry, DemoShell.last_variant]])


func _inside(control: Control, area: Control) -> bool:
	return area.get_global_rect().encloses(control.get_global_rect())


func test_the_details_keep_play_and_close_on_screen_in_a_small_window() -> void:
	for area in [Vector2(640, 480), Vector2(1280, 720), FULL_HD]:
		var launcher := await _launcher(area)
		launcher.open_details(_entry("Movement"))
		var details: DemoDetails = launcher.details()
		for i in 3:
			await await_idle_frame()
		for button: Control in [details.play_button(2), details.play_button(3), details.find_child("Close", true, false)]:
			assert_bool(_inside(button, launcher)).override_failure_message(
				"%s at %s: %s is outside %s" % [button.name, area, button.get_global_rect(), launcher.get_global_rect()]).is_true()
		launcher.free()


func test_the_details_say_the_listed_keys_are_the_defaults() -> void:
	var launcher := await _launcher()
	launcher.open_details(_entry("Sandbox"))
	var note := launcher.details().find_child("BindingsNote", true, false) as Label
	assert_bool(note.visible).is_true()
	assert_str(note.text).contains("Settings > Controls")


func test_a_resize_keeps_the_open_details_card_as_the_page_and_focus_anchor() -> void:
	var launcher := await _launcher()
	var ninth: DemoCard = launcher.cards()[8]
	var shown := ninth.entry
	ninth.pressed.emit()
	var details: DemoDetails = launcher.details()
	var play := launcher.get_viewport().gui_get_focus_owner()
	launcher.size = Vector2(1280, 720)
	await await_idle_frame()
	assert_bool(details.is_open()).is_true()
	assert_object(launcher.get_viewport().gui_get_focus_owner()).override_failure_message("the resize moved the focus off the panel").is_equal(play)
	details.close()
	var focused := launcher.get_viewport().gui_get_focus_owner()
	assert_object(focused).is_instanceof(DemoCard)
	assert_object((focused as DemoCard).entry).is_equal(shown)


func test_back_from_a_scene_the_filter_hides_shows_every_demo_and_focuses_its_card() -> void:
	DemoShell.settings.set_value(DemoSettings.DEMOS, DemoSettings.LAUNCHER_VARIANT, DemoCatalog.VARIANT_2D)
	# Path scatter has no 2D scene: run directly (F6), then Back to demos.
	assert_bool(DemoShell.focus_scene("res://demo/path_scatter/path_scatter_3d.tscn")).is_true()
	var back := await _launcher()
	assert_int(back.variant).is_equal(DemoCatalog.VARIANT_ALL)
	var focused := back.get_viewport().gui_get_focus_owner() as DemoCard
	assert_object(focused).is_not_null()
	assert_str(focused.entry.title).is_equal("Path scatter")
	# The saved choice is kept for the next visit.
	assert_int(DemoShell.settings.get_value(DemoSettings.DEMOS, DemoSettings.LAUNCHER_VARIANT)).is_equal(DemoCatalog.VARIANT_2D)


# --- DemoShell: pause and Back to demos ---------------------------------------------------------------------


func test_esc_pauses_a_demo_and_resumes_it() -> void:
	_enter_demo()
	var cancel := InputEventAction.new()
	cancel.action = &"ui_cancel"
	cancel.pressed = true
	DemoShell._unhandled_input(cancel)
	assert_bool(DemoShell.is_menu_open()).is_true()
	assert_bool(get_tree().paused).is_true()
	DemoShell._unhandled_input(cancel)
	assert_bool(DemoShell.is_menu_open()).is_false()
	assert_bool(get_tree().paused).is_false()


## Esc as a key press through the viewport, the way a player sends it.
func _press_escape() -> void:
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.physical_keycode = KEY_ESCAPE
	escape.pressed = true
	get_tree().root.push_input(escape)


func test_esc_cancels_targeting_in_a_demo_before_it_opens_the_menu() -> void:
	# The 2D scene: the 3D one shares the CommandManager wiring (SimulationDemoWorld) and the shell's path.
	for path in ["res://demo/simulation/simulation_2d.tscn"]:
		_enter_demo(path)
		for i in 3:
			await get_tree().process_frame
		var world: SimulationDemoWorld = _demo.world
		var ids: Array[int] = []
		ids.assign(world.ids)
		world.selection.select_ids(ids)
		assert_bool(world.commands.begin_targeting(Command.ATTACK_MOVE)).override_failure_message(path).is_true()
		_press_escape()
		assert_bool(world.commands.is_targeting()).override_failure_message("%s: Esc kept targeting" % path).is_false()
		assert_bool(DemoShell.is_menu_open()).override_failure_message("%s: Esc opened the menu" % path).is_false()
		_press_escape()
		assert_bool(DemoShell.is_menu_open()).override_failure_message(path).is_true()
		DemoShell.close_menu()
		_leave_demo()


func test_esc_cancels_a_placement_in_a_demo_before_it_opens_the_menu() -> void:
	for path in ["res://demo/construction/construction_2d.tscn", "res://demo/construction/construction_3d.tscn"]:
		_enter_demo(path)
		await get_tree().process_frame
		var sidebar: ConstructionSidebar = _demo.sidebar
		var tower: BuildingDefinition = _demo.TOWER
		assert_bool(sidebar.press(tower)).is_true()
		for i in 30: # the tower's 30 work at 10 work/s
			_demo.step_tick()
		assert_bool(sidebar.press(tower)).override_failure_message(path).is_true()
		assert_bool(sidebar.is_placing()).override_failure_message(path).is_true()
		_press_escape()
		assert_bool(sidebar.is_placing()).override_failure_message("%s: Esc kept placing" % path).is_false()
		assert_bool(DemoShell.is_menu_open()).override_failure_message("%s: Esc opened the menu" % path).is_false()
		_press_escape()
		assert_bool(DemoShell.is_menu_open()).override_failure_message(path).is_true()
		DemoShell.close_menu()
		_leave_demo()


func test_without_a_current_scene_esc_does_not_pause() -> void:
	# A test runner or a tool script has no current scene: the shell stays out of its way.
	assert_object(get_tree().current_scene).is_null()
	var cancel := InputEventAction.new()
	cancel.action = &"ui_cancel"
	cancel.pressed = true
	DemoShell._unhandled_input(cancel)
	assert_bool(DemoShell.is_menu_open()).is_false()
	assert_bool(get_tree().paused).is_false()
	assert_bool(DemoShell.is_menu_button_visible()).is_false()


func test_the_pause_panel_has_resume_settings_back_and_quit() -> void:
	_enter_demo()
	DemoShell.open_menu()
	var pause: Control = DemoShell.find_child("Pause", true, false)
	for button in ["Resume", "Settings", "BackToDemos", "Quit"]:
		assert_object(pause.find_child(button, true, false)).override_failure_message("no %s button" % button).is_not_null()
	(pause.find_child("Settings", true, false) as Button).pressed.emit()
	assert_bool(DemoShell.is_settings_open()).is_true()
	DemoShell.close_settings()
	assert_bool(DemoShell.is_menu_open()).is_true()
	(pause.find_child("Resume", true, false) as Button).pressed.emit()
	assert_bool(get_tree().paused).is_false()


func test_the_menu_button_is_hidden_in_the_launcher_and_shown_in_a_demo() -> void:
	var launcher: Control = load(LAUNCHER).instantiate()
	get_tree().root.add_child(launcher)
	get_tree().current_scene = launcher
	DemoShell._on_scene_changed()
	assert_bool(DemoShell.is_menu_button_visible()).is_false()
	DemoShell.open_menu()
	assert_bool(DemoShell.is_menu_open()).is_false()
	_enter_demo()
	launcher.free()
	assert_bool(DemoShell.is_menu_button_visible()).is_true()


func test_back_to_demos_keeps_the_page_the_filter_and_the_focus() -> void:
	var launcher := await _launcher()
	launcher.set_variant(DemoCatalog.VARIANT_3D)
	launcher.set_page(1)
	var card: DemoCard = launcher.cards()[2]
	var played := card.entry
	DemoShell.remember(played, 3, launcher.state())
	launcher.free()
	var back := await _launcher()
	assert_int(back.variant).is_equal(DemoCatalog.VARIANT_3D)
	assert_int(back.page).is_equal(1)
	var focused := back.get_viewport().gui_get_focus_owner()
	assert_object(focused).is_instanceof(DemoCard)
	assert_object((focused as DemoCard).entry).is_equal(played)


func test_back_to_demos_keeps_the_category_and_the_search() -> void:
	var launcher := await _launcher()
	launcher.set_category(&"combat")
	launcher.set_query("cover")
	var played: DemoEntry = launcher.cards()[0].entry
	DemoShell.remember(played, 2, launcher.state())
	launcher.free()
	var back := await _launcher()
	assert_str(String(back.category)).is_equal("combat")
	assert_str(back.query).is_equal("cover")
	assert_str((back.get_node("%Search") as LineEdit).text).is_equal("cover")
	assert_bool((back.get_node("%Chips/combat") as Button).button_pressed).is_true()
	assert_object((back.get_viewport().gui_get_focus_owner() as DemoCard).entry).is_equal(played)


func test_a_scene_run_directly_focuses_its_card_on_back_to_demos() -> void:
	assert_bool(DemoShell.focus_scene("res://demo/vision/vision_overlay_3d.tscn")).is_true()
	var back := await _launcher()
	var focused := back.get_viewport().gui_get_focus_owner() as DemoCard
	assert_str(focused.entry.title).is_equal("Vision overlay")
	assert_bool(back.cards().has(focused)).is_true()
	assert_bool(DemoShell.focus_scene("res://tests/not_a_demo.tscn")).is_false()
