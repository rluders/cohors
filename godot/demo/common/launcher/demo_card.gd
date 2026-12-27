class_name DemoCard
extends Button
## One card of the demo launcher (#489): the 16:9 thumbnail, the title, the one-line summary and a
## badge for each variant the demo has. Pressing it opens the details panel.

const MIN_SIZE := Vector2(540, 200)

var entry: DemoEntry
var _badges: HBoxContainer


func _init(demo: DemoEntry = null) -> void:
	entry = demo
	theme_type_variation = &"DemoCard"
	custom_minimum_size = MIN_SIZE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	focus_mode = Control.FOCUS_ALL
	if demo == null:
		return
	name = demo.title.validate_node_name()
	tooltip_text = demo.summary
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_KEEP_SIZE, 10)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 14)
	add_child(row)
	var frame := AspectRatioContainer.new()
	frame.name = "Thumbnail"
	frame.ratio = 16.0 / 9.0
	frame.custom_minimum_size = Vector2(280, 0)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(DemoThumbnail.new(demo))
	row.add_child(frame)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(text)
	var title := Label.new()
	title.name = "Title"
	title.text = demo.title
	title.theme_type_variation = &"HeaderSmall"
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.add_child(title)
	var category := Label.new()
	category.name = "Category"
	category.text = DemoCatalog.category_label(demo.category)
	category.theme_type_variation = &"MutedLabel"
	text.add_child(category)
	var summary := Label.new()
	summary.name = "Summary"
	summary.text = demo.summary
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.max_lines_visible = 3
	summary.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	summary.size_flags_vertical = Control.SIZE_EXPAND_FILL
	text.add_child(summary)
	var badge_row := HBoxContainer.new()
	badge_row.name = "Badges"
	text.add_child(badge_row)
	_badges = badge_row
	for dimension in [2, 3]:
		if demo.has_variant(dimension):
			var badge := Label.new()
			badge.name = "%dD" % dimension
			badge.text = "%dD" % dimension
			badge.theme_type_variation = &"Badge"
			badge_row.add_child(badge)
	for child in [text, badge_row, title, category, summary]:
		(child as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for badge: Control in badge_row.get_children():
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE


## The variants shown as badges, as "2D" / "3D".
func badges() -> PackedStringArray:
	var result: PackedStringArray = []
	if _badges != null:
		for badge in _badges.get_children():
			result.append(String(badge.name))
	return result
