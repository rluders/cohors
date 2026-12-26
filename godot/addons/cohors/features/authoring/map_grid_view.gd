@tool
class_name MapGridView
extends RefCounted
## A read-only copy of a NavigationGridResource's cells for map validation and the preview bake (#404):
## the size, origin, cell size and blocked flags, read in one call (blocked_cells()), and the walkable
## areas labelled 4-connected. Cells are (x, y) on the grid plane, row-major.

var width := 0
var height := 0
var cell_size := 1.0
var origin := Vector2.ZERO
## 0 or 1 per cell, row-major.
var blocked := PackedByteArray()


## The view of a baked grid, or null when `grid` is not a NavigationGridResource with cells.
static func from_grid(grid: Resource) -> MapGridView:
	if grid == null or not grid.has_method("blocked_cells") or not grid.has_grid():
		return null
	var view := MapGridView.new()
	view.width = grid.width_cells()
	view.height = grid.height_cells()
	view.cell_size = grid.cell_size()
	view.origin = grid.origin()
	view.blocked = grid.blocked_cells()
	if view.width <= 0 or view.height <= 0 or view.cell_size <= 0.0 or view.blocked.size() != view.width * view.height:
		return null
	return view


## The cell containing a point on the grid plane (it may lie outside the grid).
func cell_of(point: Vector2) -> Vector2i:
	return Vector2i(((point - origin) / cell_size).floor())


func has_cell(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < width and cell.y < height


func index(cell: Vector2i) -> int:
	return cell.y * width + cell.x


## True for blocked cells and every cell outside the grid.
func is_blocked(cell: Vector2i) -> bool:
	return not has_cell(cell) or blocked[index(cell)] != 0


## The centre of a cell on the grid plane.
func cell_center(cell: Vector2i) -> Vector2:
	return origin + (Vector2(cell) + Vector2(0.5, 0.5)) * cell_size


## One label per cell: -1 for blocked cells, else the id (from 0, in row-major order of first cell) of
## its 4-connected walkable area.
func labels() -> PackedInt32Array:
	var label := PackedInt32Array()
	label.resize(blocked.size())
	label.fill(-1)
	var next := 0
	var stack := PackedInt32Array()
	for start in blocked.size():
		if blocked[start] != 0 or label[start] != -1:
			continue
		label[start] = next
		stack.append(start)
		while not stack.is_empty():
			var i := stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			var x := i % width
			if x > 0 and blocked[i - 1] == 0 and label[i - 1] == -1:
				label[i - 1] = next
				stack.append(i - 1)
			if x < width - 1 and blocked[i + 1] == 0 and label[i + 1] == -1:
				label[i + 1] = next
				stack.append(i + 1)
			if i >= width and blocked[i - width] == 0 and label[i - width] == -1:
				label[i - width] = next
				stack.append(i - width)
			if i + width < blocked.size() and blocked[i + width] == 0 and label[i + width] == -1:
				label[i + width] = next
				stack.append(i + width)
		next += 1
	return label


## True when a walkable cell of area `area` (a labels() id) has its centre within `radius` plus one cell
## of `point`: a unit of that area can stand next to a node of that footprint.
func reaches(area_labels: PackedInt32Array, area: int, point: Vector2, radius: float) -> bool:
	var reach := radius + cell_size
	var low := cell_of(point - Vector2(reach, reach))
	var high := cell_of(point + Vector2(reach, reach))
	for y in range(maxi(low.y, 0), mini(high.y, height - 1) + 1):
		for x in range(maxi(low.x, 0), mini(high.x, width - 1) + 1):
			var cell := Vector2i(x, y)
			if area_labels[index(cell)] == area and cell_center(cell).distance_to(point) <= reach:
				return true
	return false
