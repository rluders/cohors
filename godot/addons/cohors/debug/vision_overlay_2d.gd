@tool
@icon("res://addons/cohors/icons/vision_overlay.svg")
class_name VisionOverlay2D
extends Node2D
## 2D vision debug overlay (M5-05): the cells the observing team has not seen, explored, sees now, or
## cannot see through (walls), plus viewer radii and facing cones, drawn immediate-mode in this one
## node (no node per cell or viewer). It only reads the VisionManager and is off unless
## `enabled_at_runtime`: while off it draws nothing and does not process. Drawing is in the plane of the
## manager's grid, whatever this node's transform.

@export var manager_path: NodePath:
	set(value):
		manager_path = value
		refresh()
@export var enabled_at_runtime := false:
	set(value):
		enabled_at_runtime = value
		refresh()
## Most cells drawn per frame; larger grids show a window around the first viewer.
@export var max_cells := 4096:
	set(value):
		max_cells = maxi(1, value)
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

var _last_tick := -1


## What the debug dock shows: cells drawn, whether the window was truncated, viewers of the observing
## team. Empty while the overlay is off or has not drawn yet.
func get_debug_stats() -> Dictionary:
	return stats.duplicate() if is_active() and int(stats["drawn_cells"]) > 0 else {}


func is_active() -> bool:
	return enabled_at_runtime and not Engine.is_editor_hint()


func refresh() -> void:
	_last_tick = -1
	set_process(is_active())
	queue_redraw()


func _ready() -> void:
	add_to_group(VisionOverlayModel.GROUP) # the debug dock toggles every node in this group
	add_to_group(VisionOverlayModel.STATS_GROUP) # and shows get_debug_stats() in its vision panel
	refresh()


func _process(_delta: float) -> void:
	var manager := model.manager
	if manager != null and is_instance_valid(manager) and manager.get_tick() != _last_tick:
		queue_redraw()


func _draw() -> void:
	stats = {"drawn_cells": 0, "truncated": false, "viewers": 0}
	model.manager = get_node_or_null(manager_path) as VisionManager if not manager_path.is_empty() else null
	if not is_active() or not model.has_grid():
		return
	_last_tick = model.manager.get_tick()
	var viewers := model.viewers()
	var focus := Vector2i.ZERO
	if not viewers.is_empty():
		focus = Vector2i(Vector2(viewers[0]["position"]) / model.cell_size())
	var area := model.visible_rect(focus, max_cells)
	stats["drawn_cells"] = area.get_area()
	stats["truncated"] = area.size != model.size()
	var states := model.states(area)
	var i := 0
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var state := states[i]
			i += 1
			if _layer_shown(state):
				draw_rect(model.cell_rect(Vector2i(x, y)), VisionOverlayModel.state_color(state))
	stats["viewers"] = viewers.size()
	for viewer in viewers:
		var cone: bool = show_cones and float(viewer["cone_angle"]) > 0.0
		if show_radii or cone:
			draw_polyline(model.cone_outline(viewer, show_cones), Color(1, 0.9, 0.2, 0.9), 1.0)


func _layer_shown(state: int) -> bool:
	match state:
		VisionOverlayModel.CellState.BLOCKED:
			return show_blocked
		VisionOverlayModel.CellState.VISIBLE:
			return show_visible
		VisionOverlayModel.CellState.EXPLORED:
			return show_explored
	return show_hidden
