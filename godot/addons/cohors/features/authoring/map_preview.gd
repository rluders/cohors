@tool
class_name MapPreview
extends RefCounted
## Renders a MapDefinition's ground grid to an Image (#404): walkable ground and blockers, one square of
## `pixels_per_cell` pixels per cell, row y of the grid plane as image row y. That is the orientation
## Minimap.background_texture stretches over the map rectangle. With markers, each start is a square in
## its slot colour and each resource spawn a smaller square, for the map list.

const GROUND_COLOR := Color(0.36, 0.45, 0.28)
const BLOCKED_COLOR := Color(0.16, 0.15, 0.14)
const RESOURCE_COLOR := Color(0.95, 0.8, 0.25)
## Start colours by slot; slots past the end reuse them in order.
const SLOT_COLORS: Array[Color] = [Color(0.0, 0.61, 0.92), Color(0.92, 0.35, 0.1), Color(0.3, 0.8, 0.35), Color(0.85, 0.3, 0.8)]


## The image, or null when the map has no readable ground grid. `pixels_per_cell` is clamped to 1..32.
static func bake(map: MapDefinition, pixels_per_cell := 4, markers := true) -> Image:
	var grid := MapGridView.from_grid(map.get_grid(MovementDomain.GROUND)) if map != null else null
	if grid == null:
		return null
	var scale := clampi(pixels_per_cell, 1, 32)
	var image := Image.create(grid.width, grid.height, false, Image.FORMAT_RGBA8)
	for y in grid.height:
		for x in grid.width:
			image.set_pixel(x, y, BLOCKED_COLOR if grid.blocked[y * grid.width + x] != 0 else GROUND_COLOR)
	if scale > 1:
		image.resize(grid.width * scale, grid.height * scale, Image.INTERPOLATE_NEAREST)
	if markers:
		var cell_pixels := float(scale) / grid.cell_size
		for spawn in map.resource_spawns:
			if spawn != null:
				_square(image, (spawn.position - grid.origin) * cell_pixels, maxf(2.0, scale * 0.75), RESOURCE_COLOR)
		for i in map.slots.size():
			if map.slots[i] != null:
				_square(image, (map.slots[i].start_position - grid.origin) * cell_pixels, maxf(3.0, scale * 1.5), SLOT_COLORS[i % SLOT_COLORS.size()])
	return image



## The ground grid without markers on an image of the map rectangle, (0, 0) to `map.size`, at the
## grid's resolution: the grid at its origin, the rest of the map blocked. Minimap.background_texture
## stretches the image over that rectangle. Null without a readable ground grid or a map size.
static func bake_map_area(map: MapDefinition, pixels_per_cell := 2) -> Image:
	var grid_image := bake(map, pixels_per_cell, false)
	if grid_image == null or map.size.x <= 0.0 or map.size.y <= 0.0:
		return null
	var grid := MapGridView.from_grid(map.get_grid(MovementDomain.GROUND))
	var pixels_per_unit := float(clampi(pixels_per_cell, 1, 32)) / grid.cell_size
	var size := Vector2i((map.size * pixels_per_unit).ceil()).max(Vector2i.ONE)
	if size.x > 16384 or size.y > 16384:
		return null
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	image.fill(BLOCKED_COLOR)
	image.blit_rect(grid_image, Rect2i(Vector2i.ZERO, grid_image.get_size()), Vector2i((grid.origin * pixels_per_unit).round()))
	return image

static func _square(image: Image, center: Vector2, side: float, color: Color) -> void:
	var half := side * 0.5
	var rect := Rect2i(Vector2i((center - Vector2(half, half)).round()), Vector2i(ceili(side), ceili(side)))
	rect = rect.intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	if rect.has_area():
		image.fill_rect(rect, color)
