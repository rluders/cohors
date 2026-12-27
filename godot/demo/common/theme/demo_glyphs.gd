class_name DemoGlyphs
extends RefCounted
## The few icons the demo front door uses (#489), drawn at run time: the default font has no ☰, ◀ or
## ▶ glyph, and a system font fallback is not there on every machine.

const MENU := &"menu"
const PREVIOUS := &"previous"
const NEXT := &"next"
const _SAMPLES := 4

static var _cache: Dictionary = {}


## A white `size` x `size` icon: MENU (three bars), PREVIOUS or NEXT (a triangle). Tint it with the
## button's icon colours.
static func texture(glyph: StringName, size := 20) -> Texture2D:
	var key := "%s:%d" % [glyph, size]
	if _cache.has(key):
		return _cache[key]
	var image := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var covered := 0
			for sy in _SAMPLES:
				for sx in _SAMPLES:
					var point := Vector2(x + (sx + 0.5) / _SAMPLES, y + (sy + 0.5) / _SAMPLES) / size
					if _inside(glyph, point):
						covered += 1
			image.set_pixel(x, y, Color(1, 1, 1, float(covered) / (_SAMPLES * _SAMPLES)))
	var result := ImageTexture.create_from_image(image)
	_cache[key] = result
	return result


## Whether `point`, in 0..1 icon space, is inside `glyph`.
static func _inside(glyph: StringName, point: Vector2) -> bool:
	match glyph:
		MENU:
			if point.x < 0.1 or point.x > 0.9:
				return false
			for bar in [0.2, 0.5, 0.8]:
				if absf(point.y - bar) < 0.08:
					return true
			return false
		PREVIOUS:
			return Geometry2D.is_point_in_polygon(point, PackedVector2Array([Vector2(0.75, 0.12), Vector2(0.75, 0.88), Vector2(0.2, 0.5)]))
		NEXT:
			return Geometry2D.is_point_in_polygon(point, PackedVector2Array([Vector2(0.25, 0.12), Vector2(0.8, 0.5), Vector2(0.25, 0.88)]))
	return false
