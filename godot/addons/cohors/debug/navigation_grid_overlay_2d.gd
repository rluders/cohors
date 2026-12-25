@tool
@icon("res://addons/cohors/icons/navigation_grid_overlay.svg")
class_name NavigationGridOverlay2D
extends Node2D
## 2D navigation debug overlay (M2-11): cell bounds, blocked cells, cost shading, chunk boundaries,
## flow arrows, a path, and the hovered cell's details, drawn immediate-mode in this one node (no node
## per cell). It reads a baked grid in the editor and the live runtime grid in play; it never writes to
## them or to the scene. Drawing is in world space, whatever this node's transform.

const COST_MAX_SHADE := 500.0

## The baked NavigationGridResource to show.
@export var grid: Resource:
	set(value):
		grid = value
		refresh()
## Optional NavigationGridRuntime: live blocked state, costs, and chunk revisions.
@export var runtime_path: NodePath:
	set(value):
		runtime_path = value
		refresh()
## Optional GridNavigationBackend: flow arrows and the path (it follows the backend's implementation).
@export var backend_path: NodePath:
	set(value):
		backend_path = value
		refresh()
## Draw in the editor (baked grid) / at runtime. Runtime drawing is off unless enabled.
@export var enabled_in_editor := true:
	set(value):
		enabled_in_editor = value
		refresh()
@export var enabled_at_runtime := false:
	set(value):
		enabled_at_runtime = value
		refresh()
## Most cells drawn per frame; larger grids show a window around the hovered cell.
@export var max_cells := 4096:
	set(value):
		max_cells = maxi(1, value)
		refresh()

@export_group("Layers")
@export var show_cell_bounds := true:
	set(value):
		show_cell_bounds = value
		refresh()
@export var show_blocked := true:
	set(value):
		show_blocked = value
		refresh()
@export var show_costs := true:
	set(value):
		show_costs = value
		refresh()
@export var show_chunks := true:
	set(value):
		show_chunks = value
		refresh()
@export var show_flow := false:
	set(value):
		show_flow = value
		refresh()
@export var show_path := false:
	set(value):
		show_path = value
		refresh()
@export var show_hover := true:
	set(value):
		show_hover = value
		refresh()

@export_group("Inputs")
## Flow arrows point towards this plane point.
@export var flow_goal := Vector2.ZERO:
	set(value):
		flow_goal = value
		refresh()
@export var path_from := Vector2.ZERO:
	set(value):
		path_from = value
		refresh()
@export var path_to := Vector2.ZERO:
	set(value):
		path_to = value
		refresh()
## At runtime, hover follows the mouse; otherwise (and in the editor) hover_point is used.
@export var track_mouse := true
@export var hover_point := Vector2.ZERO:
	set(value):
		hover_point = value
		refresh()

## Last frame: drawn_cells, truncated, flow_arrows, path_points.
var stats := {"drawn_cells": 0, "truncated": false, "flow_arrows": 0, "path_points": 0}
var hover_info: Dictionary = {}
var model := NavigationGridOverlayModel.new()


func is_active() -> bool:
	return enabled_in_editor if Engine.is_editor_hint() else enabled_at_runtime


func refresh() -> void:
	if is_inside_tree():
		queue_redraw()


func _process(_delta: float) -> void:
	if is_active() and not Engine.is_editor_hint() and track_mouse:
		var mouse := get_global_mouse_position()
		if mouse != hover_point:
			hover_point = mouse


func _resolve() -> void:
	model.grid = grid
	model.runtime = get_node_or_null(runtime_path) if not runtime_path.is_empty() else null
	model.backend = get_node_or_null(backend_path) if not backend_path.is_empty() else null
	if model.grid == null and model.runtime:
		model.grid = model.runtime.get("Grid")


func _draw() -> void:
	stats = {"drawn_cells": 0, "truncated": false, "flow_arrows": 0, "path_points": 0}
	hover_info = {}
	if not is_active():
		return
	_resolve()
	if not model.has_grid():
		return
	draw_set_transform_matrix(get_global_transform().affine_inverse())
	var area := model.visible_rect(model.cell_at(hover_point), max_cells)
	stats["drawn_cells"] = area.get_area()
	stats["truncated"] = area.size != model.size()
	var s := model.cell_size()
	var cells: Array[Vector2i] = []
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var cell := Vector2i(x, y)
			cells.append(cell)
			var rect := model.cell_rect(cell)
			if show_blocked and model.is_blocked(cell):
				draw_rect(rect, Color(0.85, 0.1, 0.1, 0.55))
			elif show_costs and model.cost_at(cell) != 100:
				var t := clampf((model.cost_at(cell) - 100.0) / (COST_MAX_SHADE - 100.0), -1.0, 1.0)
				draw_rect(rect, Color(0.2, 0.6, 1.0, 0.35 * -t) if t < 0.0 else Color(1.0, 0.75, 0.1, 0.15 + 0.4 * t))
			if show_cell_bounds:
				draw_rect(rect, Color(1, 1, 1, 0.12), false)
	if show_chunks and model.chunk_size() > 0:
		var step := model.chunk_size()
		var top_left := model.cell_rect(area.position).position
		var bottom_right := model.cell_rect(area.end - Vector2i.ONE).end
		for x in range(area.position.x, area.end.x + 1):
			if x % step == 0:
				var px := model.origin().x + x * s
				draw_line(Vector2(px, top_left.y), Vector2(px, bottom_right.y), Color(1, 1, 0, 0.6), s * 0.06)
		for y in range(area.position.y, area.end.y + 1):
			if y % step == 0:
				var py := model.origin().y + y * s
				draw_line(Vector2(top_left.x, py), Vector2(bottom_right.x, py), Color(1, 1, 0, 0.6), s * 0.06)
	if show_flow:
		var directions := model.flow_directions(flow_goal, cells, 2)
		for i in directions.size():
			if directions[i] == Vector2.ZERO:
				continue
			var c := model.cell_rect(cells[i]).get_center()
			var tip := c + directions[i] * s * 0.4
			draw_line(c - directions[i] * s * 0.3, tip, Color(0.3, 1, 0.5), s * 0.06)
			draw_line(tip, tip - directions[i].rotated(0.5) * s * 0.18, Color(0.3, 1, 0.5), s * 0.06)
			draw_line(tip, tip - directions[i].rotated(-0.5) * s * 0.18, Color(0.3, 1, 0.5), s * 0.06)
			stats["flow_arrows"] += 1
	if show_path:
		var points := model.path(path_from, path_to, 2)
		stats["path_points"] = points.size()
		if points.size() >= 2:
			draw_polyline(points, Color(0.2, 0.9, 1.0), s * 0.1)
	if show_hover:
		hover_info = model.hover_info(hover_point, flow_goal if show_flow else null, 2)
		if hover_info.get("in_bounds", false):
			draw_rect(model.cell_rect(hover_info["cell"]), Color(1, 1, 1, 0.9), false, s * 0.08)
			var font := ThemeDB.fallback_font
			draw_multiline_string(font, model.cell_rect(hover_info["cell"]).end + Vector2(s * 0.2, 0),
				NavigationGridOverlayModel.format_info(hover_info), HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, int(s * 0.35)))
