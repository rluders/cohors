@tool
@icon("res://addons/cohors/icons/vision_overlay.svg")
class_name VisionOverlay3D
extends Node3D
## 3D vision debug overlay (M5-05): the same layers as VisionOverlay2D on the (x, z) grid plane at
## `height`, drawn with one ImmediateMesh that exists only while the overlay is active (no node per
## cell or viewer, nothing saved into the scene). Off unless `enabled_at_runtime`; when off it frees
## its mesh and does not process.

@export var manager_path: NodePath:
	set(value):
		manager_path = value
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
@export var height := 0.06:
	set(value):
		height = value
		refresh()

@export_group("Layers")
@export var show_hidden := true:
	set(value):
		show_hidden = value
		refresh()
@export var show_explored := true:
	set(value):
		show_explored = value
		refresh()
@export var show_visible := true:
	set(value):
		show_visible = value
		refresh()
@export var show_blocked := true:
	set(value):
		show_blocked = value
		refresh()
@export var show_radii := true:
	set(value):
		show_radii = value
		refresh()
@export var show_cones := true:
	set(value):
		show_cones = value
		refresh()

var stats := {"drawn_cells": 0, "truncated": false, "viewers": 0}
var model := VisionOverlayModel.new()

var _mesh_instance: MeshInstance3D
var _dirty := false
var _last_tick := -1


## What the debug dock shows: cells drawn, whether the window was truncated, viewers of the observing
## team. Empty while the overlay is off or has not drawn yet.
func get_debug_stats() -> Dictionary:
	return stats.duplicate() if is_active() and int(stats["drawn_cells"]) > 0 else {}


func is_active() -> bool:
	return enabled_at_runtime and not Engine.is_editor_hint()


func refresh() -> void:
	_dirty = true
	_last_tick = -1
	if is_inside_tree():
		set_process(true)


func _ready() -> void:
	add_to_group(VisionOverlayModel.GROUP) # the debug dock toggles every node in this group
	add_to_group(VisionOverlayModel.STATS_GROUP) # and shows get_debug_stats() in its vision panel
	refresh()


func _exit_tree() -> void:
	_release()


func _process(_delta: float) -> void:
	if not is_active():
		if _dirty:
			redraw()
		else:
			set_process(false)
		return
	var manager := model.manager
	if manager != null and is_instance_valid(manager) and manager.get_tick() != _last_tick:
		_dirty = true
	if _dirty:
		redraw()


## Rebuilds the drawing now (the overlay also does this on the next frame after a change or a vision update).
func redraw() -> void:
	_dirty = false
	stats = {"drawn_cells": 0, "truncated": false, "viewers": 0}
	model.manager = get_node_or_null(manager_path) as VisionManager if not manager_path.is_empty() else null
	if not is_active() or not model.has_grid() or not is_inside_tree():
		_release()
		return
	_last_tick = model.manager.get_tick()
	_ensure_mesh()
	var mesh := _mesh_instance.mesh as ImmediateMesh
	mesh.clear_surfaces()
	var viewers := model.viewers()
	var focus := Vector2i.ZERO
	if not viewers.is_empty():
		focus = Vector2i(Vector2(viewers[0]["position"]) / model.cell_size())
	var area := model.visible_rect(focus, max_cells)
	stats["drawn_cells"] = area.get_area()
	stats["truncated"] = area.size != model.size()
	stats["viewers"] = viewers.size()
	var states := model.states(area)
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var i := 0
	var any := false
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var state := states[i]
			i += 1
			if _layer_shown(state):
				_quad(mesh, model.cell_rect(Vector2i(x, y)), VisionOverlayModel.state_color(state))
				any = true
	if not any:
		_quad(mesh, Rect2(), Color.TRANSPARENT)
	mesh.surface_end()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	var lines := 0
	for viewer in viewers:
		var cone: bool = show_cones and float(viewer["cone_angle"]) > 0.0
		if not (show_radii or cone):
			continue
		var outline := model.cone_outline(viewer, show_cones)
		for k in range(1, outline.size()):
			_line(mesh, outline[k - 1], outline[k], Color(1, 0.9, 0.2, 0.9))
			lines += 1
	if lines == 0:
		_line(mesh, Vector2.ZERO, Vector2.ZERO, Color.TRANSPARENT)
	mesh.surface_end()


func _layer_shown(state: int) -> bool:
	match state:
		VisionOverlayModel.CellState.BLOCKED:
			return show_blocked
		VisionOverlayModel.CellState.VISIBLE:
			return show_visible
		VisionOverlayModel.CellState.EXPLORED:
			return show_explored
	return show_hidden


func _ensure_mesh() -> void:
	if _mesh_instance != null:
		return
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.name = "VisionOverlayMesh"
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


func _release() -> void:
	if _mesh_instance:
		_mesh_instance.free()
		_mesh_instance = null


func _point(p: Vector2) -> Vector3:
	return Vector3(p.x, height, p.y)


func _quad(mesh: ImmediateMesh, r: Rect2, color: Color) -> void:
	var corners := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for index in [0, 1, 2, 0, 2, 3]:
		mesh.surface_set_color(color)
		mesh.surface_add_vertex(_point(corners[index]))


func _line(mesh: ImmediateMesh, a: Vector2, b: Vector2, color: Color) -> void:
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(_point(a))
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(_point(b))
