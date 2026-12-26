@tool
@icon("res://addons/cohors/icons/route_markers.svg")
class_name RouteMarkers2D
extends Node2D
## Draws the routes of the selected simulated units in 2D (#311, RouteMarkers): a line from each unit
## through its order targets and a numbered marker (1, 2, 3, ...) on each target. It redraws only when
## the RouteMarkers model refreshes (selection or order events) and, while routes are shown, when a
## unit moved: each frame it reads the route starts once (RouteMarkers.update_starts) so the first
## segment leaves from the unit. With no route shown `_process` is off. Attack-move legs (#340) use
## `attack_move_line_color` and `attack_move_marker_color`. Lengths are in
## world units; the node draws in its own space, so keep it untransformed under the world root.

## Where the orders come from.
@export var simulation: SimulationFacade:
	set(value):
		simulation = value
		markers.simulation = value
## SELECTION_CHANGED source (E-02).
@export var selection_events: EventChannel:
	set(value):
		selection_events = value
		_rebind()
## ORDER_* source (E-03), e.g. the channel SimulationFacade.emit_order_events fills.
@export var order_events: EventChannel:
	set(value):
		order_events = value
		_rebind()
## Most selected units drawn.
@export_range(1, 1024, 1, "or_greater") var max_routes := 64:
	set(value):
		max_routes = value
		markers.max_routes = value
@export var line_color := Color(0.4, 0.9, 0.4, 0.8)
@export var marker_color := Color(0.95, 0.95, 0.3, 0.95)
@export var text_color := Color.BLACK
## Colours of an attack-move leg (#340): the segment that leads to an attack-move target, and its marker.
@export var attack_move_line_color := Color(0.95, 0.35, 0.3, 0.85)
@export var attack_move_marker_color := Color(1.0, 0.55, 0.3, 0.95)
@export_range(0.01, 10.0, 0.01, "or_greater") var line_width := 0.15
@export_range(0.01, 10.0, 0.01, "or_greater") var marker_radius := 0.6
## Font size of the waypoint numbers, in world units.
@export_range(1, 64, 1, "or_greater") var font_size := 1

## The model: routes, selection, and event subscriptions.
var markers := RouteMarkers.new()


func _init() -> void:
	markers.changed.connect(_on_routes_changed)


func _enter_tree() -> void:
	_rebind()


func _ready() -> void:
	if NodeWarnings.idle_in_editor(self):
		return
	_update_processing()


## A canvas item redraws as a whole, so a moved start redraws every route.
func _process(_delta: float) -> void:
	if markers.update_starts():
		queue_redraw()


## The scene tree warnings (#398): the selection and orders channels the routes come from.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	NodeWarnings.add(warnings, NodeWarnings.missing_channel(selection_events, "selection_events", &"selection", "no route is shown, the markers never learn the selection"))
	NodeWarnings.add(warnings, NodeWarnings.channel_domain_problem(selection_events, "selection_events", &"selection"))
	NodeWarnings.add(warnings, NodeWarnings.missing_channel(order_events, "order_events", &"orders", "no route is shown, the markers never hear of an order"))
	NodeWarnings.add(warnings, NodeWarnings.channel_domain_problem(order_events, "order_events", &"orders"))
	return warnings


## Quick fixes (#398): assign the selection and orders channels other nodes of the scene use.
func get_configuration_fixes() -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	NodeWarnings.add_fix(fixes, NodeWarnings.assign_channel_fix(self, &"selection_events", &"selection"))
	NodeWarnings.add_fix(fixes, NodeWarnings.assign_channel_fix(self, &"order_events", &"orders"))
	return fixes


func _exit_tree() -> void:
	markers.unbind()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	for route in markers.routes:
		var waypoints: PackedVector2Array = route["waypoints"]
		var from: Vector2 = route["start"]
		for i in waypoints.size():
			draw_line(from, waypoints[i], leg_line_color(route, i), line_width)
			from = waypoints[i]
		for i in waypoints.size():
			draw_circle(waypoints[i], marker_radius, leg_marker_color(route, i))
			var text := str(i + 1)
			var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
			var baseline := waypoints[i] + Vector2(-size.x * 0.5, font.get_ascent(font_size) - size.y * 0.5)
			draw_string(font, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_color)


## The line colour of the segment that leads to waypoint `index` of `route`.
func leg_line_color(route: Dictionary, index: int) -> Color:
	return attack_move_line_color if RouteMarkers.is_attack_move(route, index) else line_color


## The marker colour of waypoint `index` of `route`.
func leg_marker_color(route: Dictionary, index: int) -> Color:
	return attack_move_marker_color if RouteMarkers.is_attack_move(route, index) else marker_color


func _on_routes_changed() -> void:
	_update_processing()
	queue_redraw()


## Per-frame start updates only while routes are shown.
func _update_processing() -> void:
	set_process(not markers.routes.is_empty())


func _rebind() -> void:
	if is_inside_tree() and not Engine.is_editor_hint():
		markers.bind(selection_events, order_events)
