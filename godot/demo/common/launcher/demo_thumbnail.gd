class_name DemoThumbnail
extends Control
## The 16:9 image of a demo card and of the details panel (#489): the entry's `thumbnail`, or a
## generated placeholder in the category colour with the title and the 2D/3D badges.

var entry: DemoEntry:
	set(value):
		entry = value
		queue_redraw()


func _init(demo: DemoEntry = null) -> void:
	entry = demo
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true


func is_placeholder() -> bool:
	return entry == null or entry.thumbnail == null


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	if entry == null:
		return
	if entry.thumbnail != null:
		_draw_covering(entry.thumbnail, rect)
		return
	var base := DemoCatalog.category_color(entry.category)
	draw_rect(rect, base.darkened(0.45))
	# A diagonal band of the category colour, so placeholders read as images rather than buttons.
	draw_colored_polygon(PackedVector2Array([Vector2(size.x * 0.35, 0), Vector2(size.x, 0),
		Vector2(size.x, size.y), Vector2(size.x * 0.05, size.y)]), base.darkened(0.15))
	var font := get_theme_default_font()
	var font_size := int(clampf(size.y * 0.16, 12, 48))
	var label_size := maxi(10, font_size / 2)
	draw_string(font, Vector2(size.x * 0.06, size.y * 0.18 + label_size), DemoCatalog.category_label(entry.category).to_upper(),
		HORIZONTAL_ALIGNMENT_LEFT, size.x * 0.88, label_size, Color(1, 1, 1, 0.7))
	draw_multiline_string(font, Vector2(size.x * 0.06, size.y * 0.5), entry.title, HORIZONTAL_ALIGNMENT_LEFT,
		size.x * 0.88, font_size, 2, Color.WHITE)
	var x := size.x * 0.94
	for dimension in [3, 2]:
		if not entry.has_variant(dimension):
			continue
		var text := "%dD" % dimension
		var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size)
		var badge := Rect2(x - text_size.x - 12, size.y * 0.8 - text_size.y, text_size.x + 12, text_size.y + 4)
		draw_rect(badge, Color(0, 0, 0, 0.45))
		draw_string(font, badge.position + Vector2(6, text_size.y - 2), text, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size, Color.WHITE)
		x = badge.position.x - 6


## Draws `texture` over the whole of `rect`, cropped to keep its aspect.
func _draw_covering(texture: Texture2D, rect: Rect2) -> void:
	var texture_size := texture.get_size()
	if texture_size.x <= 0 or texture_size.y <= 0 or rect.size.x <= 0 or rect.size.y <= 0:
		return
	var scale := maxf(rect.size.x / texture_size.x, rect.size.y / texture_size.y)
	var source_size := rect.size / scale
	var source := Rect2((texture_size - source_size) / 2.0, source_size)
	draw_texture_rect_region(texture, rect, source)
