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
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = Vector2(1180, 0)
	center.add_child(panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 28)
	panel.add_child(row)
	var frame := AspectRatioContainer.new()
	frame.ratio = 16.0 / 9.0
	frame.custom_minimum_size = Vector2(560, 315)
	frame.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_thumbnail = DemoThumbnail.new()
	_thumbnail.name = "Thumbnail"
	frame.add_child(_thumbnail)
	row.add_child(frame)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 10)
	row.add_child(column)
	_title = _label(column, "Title", &"HeaderMedium")
	_category = _label(column, "Category", &"MutedLabel")
	_description = _label(column, "Description", &"")
	_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_controls_heading = _label(column, "WhatToTryHeading", &"HeaderSmall")
	_controls_heading.text = "What to try"
	_controls = _label(column, "WhatToTry", &"")
	_controls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	column.add_child(buttons)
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
