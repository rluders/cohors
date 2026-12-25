@tool
@icon("res://addons/cohors/icons/navigation_grid_baker.svg")
class_name NavigationGridBaker
extends Node
## Bakes a NavigationWorld grid (C-08) from level geometry: collision shapes block cells and
## navigation meshes/polygons mark the walkable area and its travel cost (M2-04). The bake is an
## explicit action (the inspector button or bake()); it only reads the source scene.
##
## The grid plane is (x, y) in 2D and (x, z) in 3D. A cell is blocked when its centre lies within
## agent_radius of an obstacle footprint. In 3D a shape is an obstacle when its vertical extent
## overlaps (ground_level + max_step, ground_level + agent_height).

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
## u16 cost + f32 elevation + u8 blocked per cell in the serialized grid.
const BYTES_PER_CELL := 7
const NORMAL_COST := 100
const CURVE_SEGMENTS := 16

@export_tool_button("Bake navigation grid", "Bake") var bake_action := _bake_from_inspector

## The level to read. Its type (Node2D or Node3D) picks the 2D or 3D bake.
@export var source_root: NodePath
## When set, supplies cell size, chunk size, agent radius, and agent height.
@export var profile: NavigationProfile
## Collision layers that count as obstacles.
@export_flags_3d_physics var collision_mask := 1
@export var cell_size := 1.0
@export var chunk_size := 32
@export var agent_radius := 0.5
@export var agent_height := 2.0
## 3D only: the floor height, and the step the agent climbs without it counting as an obstacle.
@export var ground_level := 0.0
@export var max_step := 0.25
## The baked area on the grid plane; empty means the bounds of the geometry.
@export var map_bounds := Rect2()
## Block the outermost ring of cells, so the map edge is a wall.
@export var block_border := true
## Block walkable cells that are not connected to the largest walkable area.
@export var block_islands := true
## Refuse to bake more cells than this; the summary reports the memory estimate.
@export var max_cells := 4_000_000
## Where to save the NavigationGridResource; empty keeps it in the summary only.
@export_file("*.tres", "*.res") var output_path := ""

var last_summary: Dictionary = {}
# The plane extent of every collision shape seen, obstacle or not (a floor sets the bounds).
var _extent := Rect2()
var _has_extent := false


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if source_root.is_empty():
		warnings.append("Set source_root to the level to bake.")
	if _cell_size() <= 0.0:
		warnings.append("Cell size must be greater than 0.")
	return warnings


## Bakes the grid and returns a summary: ok, error, dimension, width, height, cell_size,
## chunk_size, agent_radius, agent_height, cells, blocked, walkable, islands_removed, memory_bytes,
## bake_msec, hash, output_path, warnings, and resource.
func bake() -> Dictionary:
	var started := Time.get_ticks_usec()
	var summary := {
		"ok": false, "error": "", "warnings": PackedStringArray(), "output_path": output_path,
		"cell_size": _cell_size(), "chunk_size": _chunk_size(), "agent_radius": _agent_radius(),
		"agent_height": _agent_height(),
	}
	last_summary = summary
	var root := get_node_or_null(source_root)
	if root == null or not root.is_inside_tree():
		return _fail(summary, "source_root does not point at a node in the tree")
	var dimension := 3 if root is Node3D else (2 if root is Node2D else 0)
	if dimension == 0:
		return _fail(summary, "source_root must be a Node2D or Node3D")
	summary["dimension"] = dimension
	var cell := _cell_size()
	if cell <= 0.0:
		return _fail(summary, "cell size must be greater than 0")

	_has_extent = false
	var obstacles: Array[Dictionary] = []
	var walkable_areas: Array[Dictionary] = []
	_collect(root, dimension, obstacles, walkable_areas, summary["warnings"])

	var bounds := map_bounds
	if not bounds.has_area():
		bounds = _geometry_bounds(obstacles, walkable_areas)
		if not bounds.has_area():
			return _fail(summary, "no collision or navigation geometry found under source_root")
	var origin := (bounds.position / cell).floor() * cell
	var end := (bounds.end / cell).ceil() * cell
	var width := maxi(1, roundi((end.x - origin.x) / cell))
	var height := maxi(1, roundi((end.y - origin.y) / cell))
	var cells := width * height
	summary["width"] = width
	summary["height"] = height
	summary["cells"] = cells
	summary["memory_bytes"] = cells * BYTES_PER_CELL
	if cells > max_cells:
		return _fail(summary, "%dx%d = %d cells exceeds max_cells %d (about %s); raise cell_size or max_cells"
			% [width, height, cells, max_cells, String.humanize_size(cells * BYTES_PER_CELL)])

	var blocked := PackedByteArray()
	blocked.resize(cells)
	var cost := PackedInt32Array()
	cost.resize(cells)
	cost.fill(NORMAL_COST)
	var elevation := PackedFloat32Array()
	elevation.resize(cells)

	if not walkable_areas.is_empty():
		_apply_walkable_areas(walkable_areas, origin, cell, width, height, blocked, cost)
	for obstacle in obstacles:
		_apply_obstacle(obstacle, origin, cell, width, height, blocked)
	if block_border:
		for x in width:
			blocked[x] = 1
			blocked[(height - 1) * width + x] = 1
		for y in height:
			blocked[y * width] = 1
			blocked[y * width + width - 1] = 1
	summary["islands_removed"] = _block_islands(blocked, width, height) if block_islands else 0

	var resource: Resource = load(GRID_RESOURCE).new()
	var error: String = resource.set_cells(width, height, cell, _chunk_size(), origin, cost, elevation, blocked)
	if not error.is_empty():
		return _fail(summary, error)
	var blocked_count := 0
	for value in blocked:
		blocked_count += value
	summary["blocked"] = blocked_count
	summary["walkable"] = cells - blocked_count
	summary["hash"] = resource.content_hash()
	summary["resource"] = resource
	if not output_path.is_empty():
		var save_error := ResourceSaver.save(resource, output_path)
		if save_error != OK:
			return _fail(summary, "could not save %s: %s" % [output_path, error_string(save_error)])
	summary["bake_msec"] = (Time.get_ticks_usec() - started) / 1000.0
	summary["ok"] = true
	return summary


func _bake_from_inspector() -> void:
	var summary := bake()
	if not summary["ok"]:
		push_error("Navigation grid bake failed: %s" % summary["error"])
		return
	print("Navigation grid baked: %dx%d cells of %s, %d blocked, %d islands removed, %s, %.1f ms, hash %s%s" % [
		summary["width"], summary["height"], summary["cell_size"], summary["blocked"],
		summary["islands_removed"], String.humanize_size(summary["memory_bytes"]), summary["bake_msec"],
		summary["hash"], (" -> " + output_path) if not output_path.is_empty() else ""])


# --- Settings ---------------------------------------------------------------------------------

func _cell_size() -> float:
	return profile.cell_size if profile else cell_size


func _chunk_size() -> int:
	return profile.chunk_size if profile else chunk_size


func _agent_radius() -> float:
	return profile.agent_radius if profile else agent_radius


func _agent_height() -> float:
	return profile.agent_height if profile else agent_height


func _fail(summary: Dictionary, message: String) -> Dictionary:
	summary["error"] = message
	return summary


# --- Geometry collection ----------------------------------------------------------------------
# A footprint is {"points": PackedVector2Array} (a polygon, or a segment with two points) or
# {"center": Vector2, "radius": float}. Walkable areas are {"points", "cost"}.

func _collect(node: Node, dimension: int, obstacles: Array[Dictionary], walkable: Array[Dictionary], warnings: PackedStringArray) -> void:
	if dimension == 3:
		_collect_3d(node, obstacles, walkable, warnings)
	else:
		_collect_2d(node, obstacles, walkable, warnings)
	for child in node.get_children():
		_collect(child, dimension, obstacles, walkable, warnings)


func _collect_3d(node: Node, obstacles: Array[Dictionary], walkable: Array[Dictionary], warnings: PackedStringArray) -> void:
	if node is NavigationRegion3D:
		var region := node as NavigationRegion3D
		if region.enabled and region.navigation_mesh:
			var mesh := region.navigation_mesh
			var vertices := mesh.get_vertices()
			for i in mesh.get_polygon_count():
				var points := PackedVector2Array()
				for index in mesh.get_polygon(i):
					var p: Vector3 = region.global_transform * vertices[index]
					points.append(Vector2(p.x, p.z))
				walkable.append({"points": points, "cost": roundi(region.travel_cost * NORMAL_COST)})
		return
	if not (node is CollisionShape3D or node is CollisionPolygon3D):
		return
	var body := node.get_parent() as CollisionObject3D
	if body == null or (body.collision_layer & collision_mask) == 0 or node.get("disabled"):
		return
	var xform: Transform3D = node.global_transform
	if node is CollisionPolygon3D:
		var polygon := node as CollisionPolygon3D
		for part in Geometry2D.decompose_polygon_in_convex(polygon.polygon):
			var points := PackedVector3Array()
			for p in part:
				points.append(Vector3(p.x, p.y, -polygon.depth * 0.5))
				points.append(Vector3(p.x, p.y, polygon.depth * 0.5))
			_add_hull_3d(xform, points, obstacles)
		return
	var shape := (node as CollisionShape3D).shape
	if shape is BoxShape3D:
		var h: Vector3 = shape.size * 0.5
		var corners := PackedVector3Array()
		for sx in [-1, 1]:
			for sy in [-1, 1]:
				for sz in [-1, 1]:
					corners.append(Vector3(h.x * sx, h.y * sy, h.z * sz))
		_add_hull_3d(xform, corners, obstacles)
	elif shape is SphereShape3D:
		var scale := xform.basis.get_scale().abs()
		var r: float = shape.radius * maxf(scale.x, maxf(scale.y, scale.z))
		var c := xform.origin
		_grow_extent(Rect2(c.x - r, c.z - r, r * 2.0, r * 2.0))
		if _in_slab(c.y - r, c.y + r):
			obstacles.append({"center": Vector2(c.x, c.z), "radius": r})
	elif shape is CylinderShape3D or shape is CapsuleShape3D:
		var r: float = shape.radius
		var half: float = shape.height * 0.5
		var points := PackedVector3Array()
		for i in CURVE_SEGMENTS:
			var a := TAU * i / CURVE_SEGMENTS
			points.append(Vector3(cos(a) * r, -half, sin(a) * r))
			points.append(Vector3(cos(a) * r, half, sin(a) * r))
		_add_hull_3d(xform, points, obstacles)
	elif shape is ConvexPolygonShape3D:
		_add_hull_3d(xform, shape.points, obstacles)
	elif shape is ConcavePolygonShape3D:
		var faces: PackedVector3Array = shape.get_faces()
		for i in range(0, faces.size() - 2, 3):
			_add_hull_3d(xform, PackedVector3Array([faces[i], faces[i + 1], faces[i + 2]]), obstacles)
	else:
		_warn_unsupported(node, shape, warnings)


func _collect_2d(node: Node, obstacles: Array[Dictionary], walkable: Array[Dictionary], warnings: PackedStringArray) -> void:
	if node is NavigationRegion2D:
		var region := node as NavigationRegion2D
		if region.enabled and region.navigation_polygon:
			var polygon := region.navigation_polygon
			var vertices := polygon.get_vertices()
			for i in polygon.get_polygon_count():
				var points := PackedVector2Array()
				for index in polygon.get_polygon(i):
					points.append(region.global_transform * vertices[index])
				walkable.append({"points": points, "cost": roundi(region.travel_cost * NORMAL_COST)})
		return
	if not (node is CollisionShape2D or node is CollisionPolygon2D):
		return
	var body := node.get_parent() as CollisionObject2D
	if body == null or (body.collision_layer & collision_mask) == 0 or node.get("disabled"):
		return
	var xform: Transform2D = node.global_transform
	if node is CollisionPolygon2D:
		var polygon := node as CollisionPolygon2D
		var points := xform * polygon.polygon
		if polygon.build_mode == CollisionPolygon2D.BUILD_SOLIDS:
			obstacles.append({"points": points})
		else:
			_add_segments(points, true, obstacles)
		return
	var shape := (node as CollisionShape2D).shape
	if shape is RectangleShape2D:
		var h: Vector2 = shape.size * 0.5
		obstacles.append({"points": xform * PackedVector2Array([Vector2(-h.x, -h.y), Vector2(h.x, -h.y), Vector2(h.x, h.y), Vector2(-h.x, h.y)])})
	elif shape is CircleShape2D:
		var scale := xform.get_scale().abs()
		obstacles.append({"center": xform.origin, "radius": shape.radius * maxf(scale.x, scale.y)})
	elif shape is CapsuleShape2D:
		var r: float = shape.radius
		var half: float = maxf(0.0, shape.height * 0.5 - r)
		var points := PackedVector2Array()
		for i in CURVE_SEGMENTS:
			var a := TAU * i / CURVE_SEGMENTS
			points.append(Vector2(cos(a) * r, sin(a) * r + (half if sin(a) >= 0.0 else -half)))
		obstacles.append({"points": Geometry2D.convex_hull(xform * points)})
	elif shape is ConvexPolygonShape2D:
		obstacles.append({"points": Geometry2D.convex_hull(xform * shape.points)})
	elif shape is ConcavePolygonShape2D:
		var segments: PackedVector2Array = xform * shape.segments
		for i in range(0, segments.size() - 1, 2):
			obstacles.append({"points": PackedVector2Array([segments[i], segments[i + 1]])})
	elif shape is SegmentShape2D:
		obstacles.append({"points": xform * PackedVector2Array([shape.a, shape.b])})
	else:
		_warn_unsupported(node, shape, warnings)


func _add_hull_3d(xform: Transform3D, local_points: PackedVector3Array, obstacles: Array[Dictionary]) -> void:
	var low := INF
	var high := -INF
	var flat := PackedVector2Array()
	for p in local_points:
		var w := xform * p
		low = minf(low, w.y)
		high = maxf(high, w.y)
		flat.append(Vector2(w.x, w.z))
	if flat.is_empty():
		return
	var rect := Rect2(flat[0], Vector2.ZERO)
	for p in flat:
		rect = rect.expand(p)
	_grow_extent(rect)
	if not _in_slab(low, high):
		return
	var hull := Geometry2D.convex_hull(flat)
	# A vertical wall projects to a line; keep it as a segment instead of dropping it.
	if hull.size() < 4:
		var a := flat[0]
		var b := flat[0]
		for p in flat:
			if p < a:
				a = p
			if p > b:
				b = p
		hull = PackedVector2Array([a, b])
	obstacles.append({"points": hull})


func _add_segments(points: PackedVector2Array, closed: bool, obstacles: Array[Dictionary]) -> void:
	var count := points.size() if closed else points.size() - 1
	for i in count:
		obstacles.append({"points": PackedVector2Array([points[i], points[(i + 1) % points.size()]])})


func _grow_extent(rect: Rect2) -> void:
	_extent = rect if not _has_extent else _extent.merge(rect)
	_has_extent = true


func _in_slab(low: float, high: float) -> bool:
	return high > ground_level + max_step and low < ground_level + _agent_height()


func _warn_unsupported(node: Node, shape: Resource, warnings: PackedStringArray) -> void:
	var message := "%s: %s is not supported by the grid bake; it was skipped and leaves no obstacle" % [
		node.get_path(), shape.get_class() if shape else "no shape"]
	warnings.append(message)
	push_warning(message)


# --- Rasterization ----------------------------------------------------------------------------

func _geometry_bounds(obstacles: Array[Dictionary], walkable: Array[Dictionary]) -> Rect2:
	var bounds := _extent
	var first := not _has_extent
	for item in obstacles + walkable:
		var rect := _footprint_rect(item)
		bounds = rect if first else bounds.merge(rect)
		first = false
	return bounds


func _footprint_rect(item: Dictionary) -> Rect2:
	if item.has("center"):
		var r: float = item["radius"]
		return Rect2(item["center"] - Vector2(r, r), Vector2(r, r) * 2.0)
	var points: PackedVector2Array = item["points"]
	var rect := Rect2(points[0], Vector2.ZERO)
	for p in points:
		rect = rect.expand(p)
	return rect


## Cells whose centres a footprint grown by `margin` can reach, clamped to the grid.
func _cell_range(rect: Rect2, margin: float, origin: Vector2, cell: float, width: int, height: int) -> Rect2i:
	var low := ((rect.position - Vector2(margin, margin) - origin) / cell).floor()
	var high := ((rect.end + Vector2(margin, margin) - origin) / cell).ceil()
	var from := Vector2i(clampi(int(low.x), 0, width), clampi(int(low.y), 0, height))
	var to := Vector2i(clampi(int(high.x), 0, width), clampi(int(high.y), 0, height))
	return Rect2i(from, to - from)


func _apply_walkable_areas(areas: Array[Dictionary], origin: Vector2, cell: float, width: int, height: int, blocked: PackedByteArray, cost: PackedInt32Array) -> void:
	# With navigation geometry present, only cells whose centre lies on it are walkable.
	blocked.fill(1)
	for area in areas:
		var points: PackedVector2Array = area["points"]
		var area_cells := _cell_range(_footprint_rect(area), 0.0, origin, cell, width, height)
		for y in range(area_cells.position.y, area_cells.end.y):
			for x in range(area_cells.position.x, area_cells.end.x):
				var centre := origin + (Vector2(x, y) + Vector2(0.5, 0.5)) * cell
				if Geometry2D.is_point_in_polygon(centre, points):
					var i := y * width + x
					blocked[i] = 0
					cost[i] = clampi(area["cost"], 1, 65535)


func _apply_obstacle(obstacle: Dictionary, origin: Vector2, cell: float, width: int, height: int, blocked: PackedByteArray) -> void:
	var radius := _agent_radius()
	var cells := _cell_range(_footprint_rect(obstacle), radius, origin, cell, width, height)
	for y in range(cells.position.y, cells.end.y):
		for x in range(cells.position.x, cells.end.x):
			var centre := origin + (Vector2(x, y) + Vector2(0.5, 0.5)) * cell
			if _distance(obstacle, centre) <= radius:
				blocked[y * width + x] = 1


func _distance(footprint: Dictionary, point: Vector2) -> float:
	if footprint.has("center"):
		return maxf(0.0, point.distance_to(footprint["center"]) - footprint["radius"])
	var points: PackedVector2Array = footprint["points"]
	if points.size() >= 3 and Geometry2D.is_point_in_polygon(point, points):
		return 0.0
	var best := INF
	var count := points.size() if points.size() >= 3 else points.size() - 1
	for i in count:
		var closest := Geometry2D.get_closest_point_to_segment(point, points[i], points[(i + 1) % points.size()])
		best = minf(best, point.distance_to(closest))
	return best


## Blocks walkable cells outside the largest 4-connected walkable area (the first in row-major
## order on a tie). Returns how many cells it blocked.
func _block_islands(blocked: PackedByteArray, width: int, height: int) -> int:
	var label := PackedInt32Array()
	label.resize(blocked.size())
	label.fill(-1)
	var sizes := PackedInt32Array()
	var stack := PackedInt32Array()
	for start in blocked.size():
		if blocked[start] != 0 or label[start] != -1:
			continue
		var id := sizes.size()
		var size := 0
		label[start] = id
		stack.append(start)
		while not stack.is_empty():
			var i := stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			size += 1
			var x := i % width
			for n in [i - 1 if x > 0 else -1, i + 1 if x < width - 1 else -1, i - width, i + width]:
				if n >= 0 and n < blocked.size() and blocked[n] == 0 and label[n] == -1:
					label[n] = id
					stack.append(n)
		sizes.append(size)
	if sizes.size() < 2:
		return 0
	var keep := 0
	for id in sizes.size():
		if sizes[id] > sizes[keep]:
			keep = id
	var removed := 0
	for i in blocked.size():
		if label[i] != -1 and label[i] != keep:
			blocked[i] = 1
			removed += 1
	return removed
