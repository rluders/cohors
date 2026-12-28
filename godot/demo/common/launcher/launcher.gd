extends Control
## Demo launcher (M0-11, #489): a card per demo discovered from each `demo/<feature>/demo_entry.tres`
## (DemoCatalog.discover), in pages. The columns follow the window width and the rows its height (3 x 3
## on 1080p); the 2D | 3D | All toggle (kept in the settings), the search and the category chips narrow
## the cards. A card opens the details panel, which plays the demo through DemoShell; Back to demos in
## the demo's pause menu returns here with the page, the filter and that card's focus.

const CARD_SEPARATION := 16
## The launcher's height besides the card grid: margins, header, toolbar, chips, paginator and footer.
const CHROME_HEIGHT := 390
const MAX_COLUMNS := 4
const MAX_ROWS := 3

var variant := DemoCatalog.VARIANT_ALL
var query := ""
var category: StringName = &""
var page := 0

var _entries: Array[DemoEntry] = []
var _visible: Array[DemoEntry] = []
var _columns := 3
var _rows := 3
var _chips: Dictionary = {}

@onready var _grid: GridContainer = %Grid
@onready var _empty: Label = %Empty
@onready var _chip_row: HFlowContainer = %Chips
@onready var _search: LineEdit = %Search
@onready var _dots: HBoxContainer = %Dots
@onready var _previous: Button = %Previous
@onready var _next: Button = %Next
@onready var _page_label: Label = %PageLabel
@onready var _variant_buttons := {
	DemoCatalog.VARIANT_2D: %Variant2D as Button,
	DemoCatalog.VARIANT_3D: %Variant3D as Button,
	DemoCatalog.VARIANT_ALL: %VariantAll as Button,
}
var _details: DemoDetails


func _ready() -> void:
	_entries = DemoCatalog.grouped(DemoCatalog.discover())
	(%Version as Label).text = "%s · technical demos" % ProjectSettings.get_setting("application/config/version", "")
	(%SettingsButton as Button).pressed.connect(DemoShell.open_settings)
	_previous.icon = DemoGlyphs.texture(DemoGlyphs.PREVIOUS)
	_next.icon = DemoGlyphs.texture(DemoGlyphs.NEXT)
	_previous.pressed.connect(func() -> void: set_page(page - 1))
	_next.pressed.connect(func() -> void: set_page(page + 1))
	var group := ButtonGroup.new()
	for value: int in _variant_buttons:
		var button := _variant_buttons[value] as Button
		button.button_group = group
		button.pressed.connect(set_variant.bind(value))
	_search.text_changed.connect(set_query)
	_build_chips()
	_details = DemoDetails.new()
	_details.play_requested.connect(play)
	_details.closed.connect(_on_details_closed)
	add_child(_details)
	resized.connect(_on_resized)

	variant = DemoShell.settings.get_value(DemoSettings.DEMOS, DemoSettings.LAUNCHER_VARIANT)
	var state := DemoShell.launcher_state
	query = state.get("query", "")
	category = state.get("category", &"")
	if not category.is_empty() and not _chips.has(category):
		category = &""
	page = state.get("page", 0)
	var focus: String = state.get("focus", "")
	if not focus.is_empty() and not _matches_filters(focus):
		# Back from a scene the filters hide (run with F6 while 2D was chosen, say): show every demo for
		# this visit, without changing the saved choice, so that its card can take the focus.
		variant = DemoCatalog.VARIANT_ALL
		category = &""
		query = ""
	_search.text = query
	_update_layout()
	_refresh(focus)
	var shown := cards()
	if get_viewport().gui_get_focus_owner() == null and not shown.is_empty():
		shown[0].grab_focus()


## Shows the demos with `value` (a DemoCatalog.VARIANT_*), and keeps the choice in the settings.
func set_variant(value: int) -> void:
	variant = value
	DemoShell.settings.set_value(DemoSettings.DEMOS, DemoSettings.LAUNCHER_VARIANT, value)
	page = 0
	_refresh()


func set_query(value: String) -> void:
	query = value
	page = 0
	if _search.text != value:
		_search.text = value
	_refresh()


## Shows one category, or every one for an empty name.
func set_category(value: StringName) -> void:
	category = value
	page = 0
	_refresh()


func set_page(value: int) -> void:
	var target := clampi(value, 0, page_count() - 1)
	if target == page:
		return
	page = target
	_refresh()
	var shown := cards()
	if not shown.is_empty():
		shown[0].grab_focus()


## The demos the filter, the search and the category leave, in card order.
func visible_entries() -> Array[DemoEntry]:
	return _visible.duplicate()


func page_size() -> int:
	return _columns * _rows


func page_count() -> int:
	return DemoCatalog.page_count(_visible.size(), page_size())


func columns() -> int:
	return _columns


## The cards of the page shown.
func cards() -> Array[DemoCard]:
	var result: Array[DemoCard] = []
	for child in _grid.get_children():
		if child is DemoCard and not child.is_queued_for_deletion():
			result.append(child)
	return result


func details() -> DemoDetails:
	return _details


func open_details(entry: DemoEntry) -> void:
	_details.open(entry, DemoShell.last_variant)


## Plays `entry` in `dimension` (2 or 3) through DemoShell, which keeps this view for Back to demos.
func play(entry: DemoEntry, dimension: int) -> void:
	DemoShell.launch(entry, dimension, state())


## The view Back to demos restores: page, category and query (the variant is in the settings).
func state() -> Dictionary:
	return {"page": page, "category": category, "query": query}


func _unhandled_input(event: InputEvent) -> void:
	if _details.is_open() or DemoShell.is_settings_open():
		return
	var step := 0
	if event is InputEventKey and event.pressed:
		match (event as InputEventKey).keycode:
			KEY_PAGEUP:
				step = -1
			KEY_PAGEDOWN:
				step = 1
	elif event is InputEventJoypadButton and event.pressed:
		match (event as InputEventJoypadButton).button_index:
			JOY_BUTTON_LEFT_SHOULDER:
				step = -1
			JOY_BUTTON_RIGHT_SHOULDER:
				step = 1
	if step != 0:
		set_page(page + step)
		get_viewport().set_input_as_handled()


func _matches_filters(entry_path: String) -> bool:
	return DemoCatalog.filter(_entries, variant, query, category).any(
		func(entry: DemoEntry) -> bool: return entry.resource_path == entry_path)


## Columns from the width and rows from the height, about 3 x 3 on 1080p.
static func layout_for(area: Vector2) -> Vector2i:
	var card := DemoCard.MIN_SIZE
	var margins := 128.0
	var cols := clampi(floori((area.x - margins + CARD_SEPARATION) / (card.x + CARD_SEPARATION)), 1, MAX_COLUMNS)
	var rows := clampi(floori((area.y - CHROME_HEIGHT + CARD_SEPARATION) / (card.y + CARD_SEPARATION)), 1, MAX_ROWS)
	return Vector2i(cols, rows)


func _on_resized() -> void:
	var before := Vector2i(_columns, _rows)
	_update_layout()
	if before != Vector2i(_columns, _rows):
		# The card to keep in view: the one the details panel shows, else the focused one. With the panel
		# open the focus stays on it; the card gets the focus back when the panel closes.
		var focused := get_viewport().gui_get_focus_owner()
		var anchor: String = (focused as DemoCard).entry.resource_path if focused is DemoCard else ""
		if _details.is_open() and _details.entry != null:
			anchor = _details.entry.resource_path
		_refresh(anchor, not _details.is_open())


func _update_layout() -> void:
	var layout := layout_for(size)
	_columns = layout.x
	_rows = layout.y
	_grid.columns = _columns


## Rebuilds the page. With `focus_path` (an entry's resource path) among the visible demos, shows its
## page, and focuses its card when `take_focus` is set.
func _refresh(focus_path: String = "", take_focus := true) -> void:
	_visible = DemoCatalog.filter(_entries, variant, query, category)
	var focus_index := -1
	for i in _visible.size():
		if _visible[i].resource_path == focus_path:
			focus_index = i
	if focus_index >= 0:
		page = floori(float(focus_index) / page_size())
	page = clampi(page, 0, page_count() - 1)
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	var first := page * page_size()
	for i in range(first, mini(first + page_size(), _visible.size())):
		var card := DemoCard.new(_visible[i])
		card.pressed.connect(open_details.bind(_visible[i]))
		_grid.add_child(card)
	_empty.visible = _visible.is_empty()
	_grid.visible = not _visible.is_empty()
	for value: int in _variant_buttons:
		(_variant_buttons[value] as Button).set_pressed_no_signal(value == variant)
	for key: StringName in _chips:
		(_chips[key] as Button).set_pressed_no_signal(key == category)
	_update_paginator()
	_link_focus()
	if focus_index >= 0 and take_focus:
		var shown := cards()
		shown[focus_index - first].grab_focus()


func _update_paginator() -> void:
	var count := page_count()
	for dot in _dots.get_children():
		_dots.remove_child(dot)
		dot.queue_free()
	for i in count:
		var dot := Panel.new()
		dot.custom_minimum_size = Vector2(12, 12)
		dot.theme_type_variation = &"PageDotCurrent" if i == page else &"PageDot"
		dot.mouse_filter = Control.MOUSE_FILTER_STOP
		dot.tooltip_text = "Page %d" % (i + 1)
		dot.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
				set_page(i))
		_dots.add_child(dot)
	_page_label.text = "Page %d / %d" % [page + 1, count]
	_previous.disabled = page == 0
	_next.disabled = page >= count - 1


## Focus neighbours between the toolbar, the cards and the paginator for keyboard and gamepad.
func _link_focus() -> void:
	var shown := cards()
	var first_chip := _chip_row.get_child(0) as Control
	for i in shown.size():
		var card := shown[i]
		if i < _columns:
			card.focus_neighbor_top = card.get_path_to(first_chip)
		if i + _columns >= shown.size():
			card.focus_neighbor_bottom = card.get_path_to(_next if not _next.disabled else _previous)
	var target := shown[0] if not shown.is_empty() else _search as Control
	for chip: Control in _chip_row.get_children():
		chip.focus_neighbor_bottom = chip.get_path_to(target)
	for button: Control in [_previous, _next]:
		button.focus_neighbor_top = button.get_path_to(shown[-1] if not shown.is_empty() else first_chip)


func _build_chips() -> void:
	var group := ButtonGroup.new()
	var keys: Array[StringName] = [&""]
	keys.append_array(DemoCatalog.categories(_entries))
	for key in keys:
		var chip := Button.new()
		chip.name = "All" if key.is_empty() else String(key)
		chip.text = "All categories" if key.is_empty() else DemoCatalog.category_label(key)
		chip.theme_type_variation = &"Chip"
		chip.toggle_mode = true
		chip.button_group = group
		chip.pressed.connect(set_category.bind(key))
		_chip_row.add_child(chip)
		_chips[key] = chip


func _on_details_closed() -> void:
	var entry := _details.entry
	for card in cards():
		if card.entry == entry:
			card.grab_focus()
