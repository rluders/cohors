class_name NavigationGridOverlayModel
extends RefCounted
## What the navigation overlays (M2-11) draw, independent of 2D or 3D. It reads a baked
## NavigationGridResource and, when given, the live NavigationGridRuntime (state and revisions) and a
## GridNavigationBackend (flow arrows and the path). It never writes to any of them. Coordinates
## are on the grid plane: (x, y) in 2D, (x, z) in 3D.

var grid: Resource
var runtime: Node
var backend: Node


func has_grid() -> bool:
	return grid != null and grid.has_grid()


func size() -> Vector2i:
	return Vector2i(grid.width_cells(), grid.height_cells()) if has_grid() else Vector2i.ZERO


func cell_size() -> float:
	return grid.cell_size() if has_grid() else 0.0


func origin() -> Vector2:
	return grid.origin() if has_grid() else Vector2.ZERO


func chunk_size() -> int:
	return grid.chunk_size() if has_grid() else 0


## The plane rectangle of a cell.
func cell_rect(cell: Vector2i) -> Rect2:
	var s := cell_size()
	return Rect2(origin() + Vector2(cell) * s, Vector2(s, s))


func cell_at(point: Vector2) -> Vector2i:
	return grid.world_to_cell(point) if has_grid() else Vector2i(-1, -1)


func in_bounds(cell: Vector2i) -> bool:
	return Rect2i(Vector2i.ZERO, size()).has_point(cell)


## At most `budget` cells: the whole grid when it fits, else a square window centred on `focus`.
func visible_rect(focus: Vector2i, budget: int) -> Rect2i:
	var full := Rect2i(Vector2i.ZERO, size())
	if full.get_area() <= budget:
		return full
	var side := maxi(1, int(floor(sqrt(float(maxi(budget, 1))))))
	var window := Vector2i(mini(side, full.size.x), mini(side, full.size.y))
	var start := (focus - window / 2).clamp(Vector2i.ZERO, full.size - window)
	return Rect2i(start, window)


func is_blocked(cell: Vector2i) -> bool:
	if runtime and runtime.has_grid():
		return runtime.is_blocked(cell)
	return grid.is_blocked(cell.x, cell.y)


func cost_at(cell: Vector2i) -> int:
	if runtime and runtime.has_grid():
		return runtime.cost_at(cell)
	return grid.cost_at(cell.x, cell.y)


func chunk_of(cell: Vector2i) -> Vector2i:
	return grid.chunk_of(cell)


func chunk_revision(chunk: Vector2i) -> int:
	if runtime and runtime.has_grid():
		return runtime.get_chunk_revision(chunk)
	return grid.chunk_revision(chunk)


## Flow directions for the given cell centres, from the backend in one batched call; empty without a
## prepared backend.
func flow_directions(goal: Vector2, cells: Array[Vector2i], dimension: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	if backend == null or not backend.get("IsPrepared"):
		return out
	if dimension == 2:
		var points := PackedVector2Array()
		for cell in cells:
			points.append(cell_rect(cell).get_center())
		return backend.get_flow_directions(goal, points)
	var points3 := PackedVector3Array()
	for cell in cells:
		var c := cell_rect(cell).get_center()
		points3.append(Vector3(c.x, 0, c.y))
	for d: Vector3 in backend.get_flow_directions(Vector3(goal.x, 0, goal.y), points3):
		out.append(Vector2(d.x, d.z))
	return out


## The backend's path between two plane points (so it follows the backend's implementation).
func path(from: Vector2, to: Vector2, dimension: int) -> PackedVector2Array:
	if backend == null or not backend.get("IsPrepared"):
		return PackedVector2Array()
	if dimension == 2:
		return backend.find_path(from, to)
	var out := PackedVector2Array()
	for p: Vector3 in backend.find_path(Vector3(from.x, 0, from.y), Vector3(to.x, 0, to.y)):
		out.append(Vector2(p.x, p.z))
	return out


## Everything about the cell under a plane point, plus the profile values in use.
func hover_info(point: Vector2, flow_goal: Variant, dimension: int) -> Dictionary:
	if not has_grid():
		return {}
	var cell := cell_at(point)
	var info := {"cell": cell, "in_bounds": in_bounds(cell)}
	if info["in_bounds"]:
		var chunk := chunk_of(cell)
		info["blocked"] = is_blocked(cell)
		info["cost"] = cost_at(cell)
		info["chunk"] = chunk
		info["chunk_revision"] = chunk_revision(chunk)
		if flow_goal is Vector2:
			var cells: Array[Vector2i] = [cell]
			var directions := flow_directions(flow_goal, cells, dimension)
			info["flow"] = directions[0] if not directions.is_empty() else Vector2.ZERO
	var profile: Resource = backend.get("Profile") if backend else null
	if profile:
		info["profile"] = {
			"cell_size": profile.cell_size, "chunk_size": profile.chunk_size, "agent_radius": profile.agent_radius,
			"diagonal_policy": NavigationProfile.DiagonalPolicy.keys()[profile.diagonal_policy],
			"implementation": backend.get_implementation() if backend.has_method("get_implementation") else "",
		}
	return info


static func format_info(info: Dictionary) -> String:
	if info.is_empty():
		return ""
	if not info["in_bounds"]:
		return "cell %s (outside)" % [info["cell"]]
	var lines := PackedStringArray([
		"cell %s  %s  cost %.2f" % [info["cell"], "blocked" if info["blocked"] else "walkable", info["cost"] / 100.0],
		"chunk %s  revision %d" % [info["chunk"], info["chunk_revision"]],
	])
	if info.has("flow"):
		lines.append("flow %s" % [info["flow"]])
	if info.has("profile"):
		var p: Dictionary = info["profile"]
		lines.append("profile: cell %s, chunk %s, radius %s, %s, %s" % [p["cell_size"], p["chunk_size"], p["agent_radius"], p["diagonal_policy"], p["implementation"]])
	return "\n".join(lines)
