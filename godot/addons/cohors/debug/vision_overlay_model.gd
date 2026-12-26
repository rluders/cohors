@tool
class_name VisionOverlayModel
extends RefCounted
## What the vision overlays (M5-05) draw, independent of 2D or 3D: the state of every cell for the
## observing team (hidden, explored, visible, or blocked), the viewer radii, and the facing cones. It
## reads a VisionManager and its VisionGrid (C-15) and never writes to them. Coordinates are on the
## grid plane: (x, y) in 2D, (x, z) in 3D.

enum CellState { HIDDEN, EXPLORED, VISIBLE, BLOCKED }

## Group the overlays join so the debug dock (M7-02) can toggle them.
const GROUP := &"cohors_vision_overlay"
## Group the dock reads `get_debug_stats()` from.
const STATS_GROUP := &"cohors_vision_debug"
const CONE_STEPS := 16

var manager: VisionManager


func has_grid() -> bool:
	return manager != null and manager.get_vision_grid() != null


func size() -> Vector2i:
	if not has_grid():
		return Vector2i.ZERO
	var grid := manager.get_vision_grid()
	return Vector2i(grid.width_cells, grid.height_cells)


func cell_size() -> float:
	return manager.grid_cell_size if manager != null else 0.0


func team() -> int:
	return manager.observing_team if manager != null else 0


func cell_rect(cell: Vector2i) -> Rect2:
	var s := cell_size()
	return Rect2(Vector2(cell) * s, Vector2(s, s))


## At most `budget` cells: the whole grid when it fits, else a square window centred on `focus`.
func visible_rect(focus: Vector2i, budget: int) -> Rect2i:
	var full := Rect2i(Vector2i.ZERO, size())
	if full.get_area() <= budget:
		return full
	var side := maxi(1, int(floor(sqrt(float(maxi(budget, 1))))))
	var window := Vector2i(mini(side, full.size.x), mini(side, full.size.y))
	var start := (focus - window / 2).clamp(Vector2i.ZERO, full.size - window)
	return Rect2i(start, window)


## The state of one cell for the observing team. A wall is BLOCKED whatever else is true of it.
func cell_state(cell: Vector2i) -> int:
	var grid := manager.get_vision_grid()
	if grid.is_blocked(cell):
		return CellState.BLOCKED
	if grid.is_visible(team(), cell):
		return CellState.VISIBLE
	if grid.is_explored(team(), cell):
		return CellState.EXPLORED
	return CellState.HIDDEN


## The state of every cell in `area`, row by row, as a PackedByteArray of CellState values.
func states(area: Rect2i) -> PackedByteArray:
	if not has_grid():
		return PackedByteArray()
	# One batched crossing into the backend for the whole rectangle (see VisionGrid.get_overlay_bytes).
	return manager.get_vision_grid().get_overlay_bytes(team(), area.position.x, area.position.y, area.size.x, area.size.y)


## Viewers of the observing team: dictionaries with position, radius, facing, cone_angle.
func viewers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if manager == null:
		return out
	for viewer in manager.get_viewers():
		if int(viewer["team"]) == team():
			out.append(viewer)
	return out


## Outline of a viewer's cone (or full circle) as plane points, centre first and last, for drawing.
## The cone is the same one the backend uses: full angle `cone_angle` around `facing`; `as_cone`
## false draws the plain radius circle instead.
func cone_outline(viewer: Dictionary, as_cone: bool = true) -> PackedVector2Array:
	var centre: Vector2 = viewer["position"]
	var radius: float = viewer["radius"]
	var angle: float = viewer["cone_angle"]
	var facing: Vector2 = viewer["facing"]
	var points := PackedVector2Array()
	if not as_cone or angle <= 0.0 or angle >= TAU or facing == Vector2.ZERO:
		for i in CONE_STEPS * 2 + 1:
			points.append(centre + Vector2.from_angle(TAU * i / (CONE_STEPS * 2)) * radius)
		return points
	var start := facing.angle() - angle * 0.5
	points.append(centre)
	for i in CONE_STEPS + 1:
		points.append(centre + Vector2.from_angle(start + angle * i / CONE_STEPS) * radius)
	points.append(centre)
	return points


static func state_color(state: int) -> Color:
	match state:
		CellState.BLOCKED:
			return Color(0.85, 0.1, 0.1, 0.6)
		CellState.VISIBLE:
			return Color(0.2, 1.0, 0.3, 0.35)
		CellState.EXPLORED:
			return Color(0.3, 0.5, 1.0, 0.3)
	return Color(0.0, 0.0, 0.0, 0.35)
