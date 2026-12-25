@tool
@icon("res://addons/cohors/icons/navigation_grid_overlay.svg")
class_name NavigationGridOverlay3D
extends Node3D
## 3D navigation debug overlay (M2-11): the same layers as NavigationGridOverlay2D, drawn on the
## (x, z) grid plane at `height` with one ImmediateMesh and one Label3D. Both are internal children
## created while the overlay is active and freed when it is not: no node per cell, nothing saved into
## the scene. Drawing is in world space.

const COST_MAX_SHADE := 500.0

@export var grid: Resource:
	set(value):
		grid = value
		refresh()
@export var runtime_path: NodePath:
	set(value):
		runtime_path = value
		refresh()
@export var backend_path: NodePath:
	set(value):
		backend_path = value
		refresh()
@export var enabled_in_editor := true:
	set(value):
		enabled_in_editor = value
		refresh()
@export var enabled_at_runtime := false:
	set(value):
		enabled_at_runtime = value
		refresh()
@export var max_cells := 4096:
	set(value):
		max_cells = maxi(1, value)
		refresh()
## World height of the drawing, just above the ground.
@export var height := 0.05:
	set(value):
		height = value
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
## Plane points (x, z).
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
@export var track_mouse := true
@export var hover_point := Vector2.ZERO:
	set(value):
		hover_point = value
		refresh()

var stats := {"drawn_cells": 0, "truncated": false, "flow_arrows": 0, "path_points": 0}
var hover_info: Dictionary = {}
var model := NavigationGridOverlayModel.new()

var _mesh_instance: MeshInstance3D
var _label: Label3D
var _dirty := false


func is_active() -> bool:
	return enabled_in_editor if Engine.is_editor_hint() else enabled_at_runtime


func refresh() -> void:
	_dirty = true
	if is_inside_tree():
		set_process(true)


func _ready() -> void:
	refresh()


func _exit_tree() -> void:
	_release()


func _process(_delta: float) -> void:
	if is_active() and not Engine.is_editor_hint() and track_mouse:
		var point := _mouse_on_plane()
		if point != null and point != hover_point:
			hover_point = point
	if _dirty:
		redraw()


## Rebuilds the drawing now (the overlay also does this on the next frame after any change).
func redraw() -> void:
	_dirty = false
	stats = {"drawn_cells": 0, "truncated": false, "flow_arrows": 0, "path_points": 0}
	hover_info = {}
	model.grid = grid
	model.runtime = get_node_or_null(runtime_path) if not runtime_path.is_empty() else null
	model.backend = get_node_or_null(backend_path) if not backend_path.is_empty() else null
	if model.grid == null and model.runtime:
		model.grid = model.runtime.get("Grid")
	if not is_active() or not model.has_grid() or not is_inside_tree():
		_release()
		return
	_ensure_nodes()
	var mesh := _mesh_instance.mesh as ImmediateMesh
	mesh.clear_surfaces()
	var area := model.visible_rect(model.cell_at(hover_point), max_cells)
	stats["drawn_cells"] = area.get_area()
	stats["truncated"] = area.size != model.size()
	var s := model.cell_size()
	var cells: Array[Vector2i] = []
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			cells.append(Vector2i(x, y))

	if show_blocked or show_costs:
		mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		var any := false
		for cell in cells:
			var color := Color.TRANSPARENT
			if show_blocked and model.is_blocked(cell):
				color = Color(0.85, 0.1, 0.1, 0.55)
			elif show_costs and model.cost_at(cell) != 100:
				var t := clampf((model.cost_at(cell) - 100.0) / (COST_MAX_SHADE - 100.0), -1.0, 1.0)
				color = Color(0.2, 0.6, 1.0, 0.35 * -t) if t < 0.0 else Color(1.0, 0.75, 0.1, 0.15 + 0.4 * t)
			if color.a > 0.0:
				_quad(mesh, model.cell_rect(cell), color)
				any = true
		if not any:
			_quad(mesh, Rect2(), Color.TRANSPARENT)
		mesh.surface_end()

	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	var lines := 0
	if show_cell_bounds:
		for cell in cells:
			var r := model.cell_rect(cell)
			lines += _rect_lines(mesh, r, Color(1, 1, 1, 0.15))
	if show_chunks and model.chunk_size() > 0:
		var top_left := model.cell_rect(area.position).position
		var bottom_right := model.cell_rect(area.end - Vector2i.ONE).end
		for x in range(area.position.x, area.end.x + 1):
			if x % model.chunk_size() == 0:
				var px := model.origin().x + x * s
				lines += _line(mesh, Vector2(px, top_left.y), Vector2(px, bottom_right.y), Color(1, 1, 0, 0.8))
		for y in range(area.position.y, area.end.y + 1):
			if y % model.chunk_size() == 0:
				var py := model.origin().y + y * s
				lines += _line(mesh, Vector2(top_left.x, py), Vector2(bottom_right.x, py), Color(1, 1, 0, 0.8))
	if show_flow:
		var directions := model.flow_directions(flow_goal, cells, 3)
		for i in directions.size():
			if directions[i] == Vector2.ZERO:
				continue
			var c := model.cell_rect(cells[i]).get_center()
			var tip := c + directions[i] * s * 0.4
			lines += _line(mesh, c - directions[i] * s * 0.3, tip, Color(0.3, 1, 0.5))
			lines += _line(mesh, tip, tip - directions[i].rotated(0.5) * s * 0.18, Color(0.3, 1, 0.5))
			lines += _line(mesh, tip, tip - directions[i].rotated(-0.5) * s * 0.18, Color(0.3, 1, 0.5))
			stats["flow_arrows"] += 1
	if show_path:
		var points := model.path(path_from, path_to, 3)
		stats["path_points"] = points.size()
		for i in range(1, points.size()):
			lines += _line(mesh, points[i - 1], points[i], Color(0.2, 0.9, 1.0))
	if show_hover:
		hover_info = model.hover_info(hover_point, flow_goal if show_flow else null, 3)
		if hover_info.get("in_bounds", false):
			lines += _rect_lines(mesh, model.cell_rect(hover_info["cell"]), Color(1, 1, 1, 1))
	if lines == 0:
		_line(mesh, Vector2.ZERO, Vector2.ZERO, Color.TRANSPARENT)
	mesh.surface_end()

	_label.visible = show_hover and hover_info.get("in_bounds", false)
	if _label.visible:
		var r := model.cell_rect(hover_info["cell"])
		_label.global_position = Vector3(r.end.x, height + s * 0.5, r.position.y)
		_label.pixel_size = s * 0.004
		_label.text = NavigationGridOverlayModel.format_info(hover_info)


func _ensure_nodes() -> void:
	if _mesh_instance == null:
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = "OverlayMesh"
		_mesh_instance.mesh = ImmediateMesh.new()
		_mesh_instance.top_level = true
		_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.vertex_color_use_as_albedo = true
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mesh_instance.material_override = material
		add_child(_mesh_instance, false, Node.INTERNAL_MODE_BACK)
	if _label == null:
		_label = Label3D.new()
		_label.name = "OverlayHover"
		_label.top_level = true
		_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_label.no_depth_test = true
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		add_child(_label, false, Node.INTERNAL_MODE_BACK)


func _release() -> void:
	if _mesh_instance:
		_mesh_instance.free()
		_mesh_instance = null
	if _label:
		_label.free()
		_label = null


func _point(p: Vector2) -> Vector3:
	return Vector3(p.x, height, p.y)


func _quad(mesh: ImmediateMesh, r: Rect2, color: Color) -> void:
	var corners := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for index in [0, 1, 2, 0, 2, 3]:
		mesh.surface_set_color(color)
		mesh.surface_add_vertex(_point(corners[index]))


func _line(mesh: ImmediateMesh, a: Vector2, b: Vector2, color: Color) -> int:
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(_point(a))
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(_point(b))
	return 1


func _rect_lines(mesh: ImmediateMesh, r: Rect2, color: Color) -> int:
	var c := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for i in 4:
		_line(mesh, c[i], c[(i + 1) % 4], color)
	return 4


func _mouse_on_plane() -> Variant:
	var viewport := get_viewport()
	if viewport == null:
		return null
	# The spatial picking seam (C-03) owns camera access.
	var picking: RefCounted = Picking.for_viewport(viewport)
	if picking.get_dimension() != SpatialDimension.DIM_3D:
		return null
	picking.ground_height = height
	var hit: Variant = picking.screen_to_world(viewport.get_mouse_position())
	return Vector2(hit.x, hit.z) if hit != null else null
