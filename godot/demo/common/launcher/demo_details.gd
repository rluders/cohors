class_name DemoDetails
extends Control
## The details panel of the demo launcher (#489): a larger thumbnail, the full description, what to
## try, and Play 2D / Play 3D for the variants the demo has (a missing one is hidden). The last
## variant played has the focus; Enter plays it and Esc (or a click outside) closes the panel.

signal play_requested(entry: DemoEntry, dimension: int)
signal closed

var entry: DemoEntry

var _thumbnail: DemoThumbnail
var _title: Label
var _category: Label
var _description: Label
var _controls_heading: Label
var _controls: Label
var _play: Dictionary = {}
var _close: Button
var _panel: PanelContainer
var _scroll: ScrollContainer
var _row: BoxContainer
var _frame: AspectRatioContainer
var _bindings_note: Label
var _preferred := 3


func _init() -> void:
	name = "Details"
	visible = false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var backdrop := Panel.new()
	backdrop.name = "Backdrop"
	backdrop.theme_type_variation = &"Backdrop"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			close())
	add_child(backdrop)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	center.add_child(_panel)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 16)
	_panel.add_child(outer)
	# The content scrolls inside a box sized to the window; the Play and Close row stays below it.
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(_scroll)
	_row = BoxContainer.new()
	_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_row.add_theme_constant_override("separation", 28)
	_scroll.add_child(_row)
	_frame = AspectRatioContainer.new()
	_frame.ratio = 16.0 / 9.0
	_frame.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_thumbnail = DemoThumbnail.new()
	_thumbnail.name = "Thumbnail"
	_frame.add_child(_thumbnail)
	_row.add_child(_frame)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 10)
	_row.add_child(column)
	_title = _label(column, "Title", &"HeaderMedium")
	_category = _label(column, "Category", &"MutedLabel")
	_description = _label(column, "Description", &"")
	_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_controls_heading = _label(column, "WhatToTryHeading", &"HeaderSmall")
	_controls_heading.text = "What to try"
	_controls = _label(column, "WhatToTry", &"")
	_controls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bindings_note = _label(column, "BindingsNote", &"MutedLabel")
	_bindings_note.text = "Keys and buttons are the defaults; Settings > Controls shows yours."
	_bindings_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	outer.add_child(buttons)
	for dimension in [2, 3]:
		var play := Button.new()
		play.name = "Play%dD" % dimension
		play.text = "Play %dD" % dimension
		play.custom_minimum_size = Vector2(160, 52)
		play.pressed.connect(func() -> void: play_requested.emit(entry, dimension))
		buttons.add_child(play)
		_play[dimension] = play
	var push := Control.new()
	push.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(push)
	_close = Button.new()
	_close.name = "Close"
	_close.text = "Close (Esc)"
	_close.pressed.connect(close)
	buttons.add_child(_close)
	resized.connect(func() -> void: fit(size))
	fit(Vector2(1920, 1080))


## Lays the panel out for an `area` (the launcher's size): side by side when there is room, the
## thumbnail above the text in a narrow window, and never wider or taller than the area, so that the
## Play and Close buttons stay on screen.
func fit(area: Vector2) -> void:
	var width := clampf(area.x - 48.0, 320.0, 1180.0)
	var narrow := width < 1000.0
	_row.vertical = narrow
	var inner := width - 48.0
	var thumb := minf(480.0 if narrow else 560.0, inner)
	_frame.custom_minimum_size = Vector2(thumb, thumb * 9.0 / 16.0)
	_panel.custom_minimum_size = Vector2(width, 0)
	# Panel margins (2 x 20) and the button row (52 + 16) take the rest of the height.
	_scroll.custom_minimum_size = Vector2(inner, clampf(area.y - 48.0 - 40.0 - 68.0, 120.0, 560.0))


## Shows `demo`, with the focus on Play of `preferred` (2 or 3) when it has that variant.
func open(demo: DemoEntry, preferred: int) -> void:
	entry = demo
	_preferred = preferred
	_thumbnail.entry = demo
	_title.text = demo.title
	_category.text = DemoCatalog.category_label(demo.category)
	_description.text = demo.description if not demo.description.is_empty() else demo.summary
	_controls_heading.visible = not demo.controls.is_empty()
	_controls.visible = not demo.controls.is_empty()
	_controls.text = demo.controls
	_bindings_note.visible = not demo.controls.is_empty()
	var shown: Array[Button] = []
	for dimension: int in _play:
		var button := _play[dimension] as Button
		button.visible = demo.has_variant(dimension)
		if button.visible:
			shown.append(button)
	for button in shown:
		button.focus_neighbor_top = button.get_path_to(_close)
		button.focus_neighbor_bottom = button.get_path_to(_close)
	visible = true
	play_button(default_variant(preferred)).grab_focus()


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func is_open() -> bool:
	return visible


## `preferred` when the demo has it, else the variant it has.
func default_variant(preferred: int) -> int:
	if entry != null and entry.has_variant(preferred):
		return preferred
	return 3 if entry != null and entry.has_variant(3) else 2


## The Play button of `dimension` (hidden when the demo has no such variant).
func play_button(dimension: int) -> Button:
	return _play.get(dimension)


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept") and not get_viewport().gui_get_focus_owner() is BaseButton:
		play_requested.emit(entry, default_variant(_preferred))
		get_viewport().set_input_as_handled()


func _label(parent: Control, node_name: String, variation: StringName) -> Label:
	var label := Label.new()
	label.name = node_name
	label.theme_type_variation = variation
	parent.add_child(label)
	return label
