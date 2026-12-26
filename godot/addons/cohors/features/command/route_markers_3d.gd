@tool
@icon("res://addons/cohors/icons/route_markers.svg")
class_name RouteMarkers3D
extends Node3D
## Draws the routes of the selected simulated units in 3D (#311, RouteMarkers) on the (x, z) plane at
## `height`: one ImmediateMesh holds the lines between order targets and a diamond on each target, a
## second one the first segment of each route (unit to first target), and a billboard Label3D numbers
## each target (1, 2, 3, ...). Labels are pooled and the route mesh is rebuilt only when the
## RouteMarkers model refreshes (selection or order events). While routes are shown, each frame reads
## the route starts once (RouteMarkers.update_starts) and, when a unit moved, rebuilds only the
## first-segment mesh; with no route shown `_process` is off. The node draws in its own space, so keep
## it untransformed under the world root. Attack-move legs (#340) use `attack_move_line_color` and
## `attack_move_marker_color`.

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
## Height of the lines and markers above the ground plane.
@export var height := 0.1
@export var line_color := Color(0.4, 0.9, 0.4, 0.9)
@export var marker_color := Color(0.95, 0.95, 0.3, 1.0)
## Colours of an attack-move leg (#340): the segment that leads to an attack-move target, its diamond and number.
@export var attack_move_line_color := Color(0.95, 0.35, 0.3, 0.9)
@export var attack_move_marker_color := Color(1.0, 0.55, 0.3, 1.0)
@export_range(0.01, 10.0, 0.01, "or_greater") var marker_radius := 0.6
## Label height above the marker.
@export var label_offset := 1.0
@export_range(1, 256, 1, "or_greater") var label_font_size := 48
@export_range(0.001, 1.0, 0.001) var label_pixel_size := 0.02

## The model: routes, selection, and event subscriptions.
var markers := RouteMarkers.new()

var _mesh_instance: MeshInstance3D
var _starts_instance: MeshInstance3D
var _labels: Array[Label3D] = []


func _init() -> void:
	markers.changed.connect(_rebuild)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.no_depth_test = true
	_mesh_instance = _mesh_node("Routes", material)
	_starts_instance = _mesh_node("Starts", material)


func _enter_tree() -> void:
	_rebind()


func _ready() -> void:
	if NodeWarnings.idle_in_editor(self):
		return
	_update_processing()


func _process(_delta: float) -> void:
	if markers.update_starts():
		_rebuild_starts()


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


## The line colour of the segment that leads to waypoint `index` of `route`.
func leg_line_color(route: Dictionary, index: int) -> Color:
	return attack_move_line_color if RouteMarkers.is_attack_move(route, index) else line_color


## The marker colour of waypoint `index` of `route`.
func leg_marker_color(route: Dictionary, index: int) -> Color:
	return attack_move_marker_color if RouteMarkers.is_attack_move(route, index) else marker_color


## The colours of the shown labels, in route order.
func label_colors() -> Array[Color]:
	var colors: Array[Color] = []
	for label in _labels:
		if label.visible:
			colors.append(label.modulate)
	return colors


## Number labels currently shown, one per waypoint.
func visible_label_count() -> int:
	return _labels.filter(func(label: Label3D) -> bool: return label.visible).size()


## The drawn start of each route's first segment, on the simulation plane, in route order.
func first_segment_starts() -> PackedVector2Array:
	var starts := PackedVector2Array()
	var mesh := _starts_instance.mesh as ImmediateMesh
	if mesh.get_surface_count() == 0:
		return starts
	var vertices: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for i in range(0, vertices.size(), 2):
		starts.append(Vector2(vertices[i].x, vertices[i].z))
	return starts


## The texts of the shown labels, in route order.
func label_texts() -> Array[String]:
	var texts: Array[String] = []
	for label in _labels:
		if label.visible:
			texts.append(label.text)
	return texts


func _rebuild() -> void:
	var mesh := _mesh_instance.mesh as ImmediateMesh
	mesh.clear_surfaces()
	var shown := 0
	if markers.marker_count() > 0:
		mesh.surface_begin(Mesh.PRIMITIVE_LINES)
		for route in markers.routes:
			var waypoints: PackedVector2Array = route["waypoints"]
			for i in waypoints.size():
				if i > 0:
					_line(mesh, waypoints[i - 1], waypoints[i], leg_line_color(route, i))
				_diamond(mesh, waypoints[i], leg_marker_color(route, i))
				_label(shown, waypoints[i], str(i + 1), leg_marker_color(route, i))
				shown += 1
		mesh.surface_end()
	for i in range(shown, _labels.size()):
		_labels[i].visible = false
	_rebuild_starts()
	_update_processing()


## The first segment of each route, from its start to its first waypoint.
func _rebuild_starts() -> void:
	var mesh := _starts_instance.mesh as ImmediateMesh
	mesh.clear_surfaces()
	if markers.marker_count() == 0:
		return
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for route in markers.routes:
		var waypoints: PackedVector2Array = route["waypoints"]
		if not waypoints.is_empty():
			_line(mesh, route["start"], waypoints[0], leg_line_color(route, 0))
	mesh.surface_end()


## Per-frame start updates only while routes are shown.
func _update_processing() -> void:
	set_process(not markers.routes.is_empty())


func _mesh_node(node_name: String, material: Material) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = ImmediateMesh.new()
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.material_override = material
	add_child(instance, false, INTERNAL_MODE_FRONT)
	return instance


func _label(index: int, point: Vector2, text: String, color: Color) -> void:
	if index >= _labels.size():
		var created := Label3D.new()
		created.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		created.no_depth_test = true
		created.fixed_size = false
		add_child(created, false, INTERNAL_MODE_FRONT)
		_labels.append(created)
	var label := _labels[index]
	label.font_size = label_font_size
	label.pixel_size = label_pixel_size
	label.modulate = color
	label.text = text
	label.position = Vector3(point.x, height + label_offset, point.y)
	label.visible = true


func _line(mesh: ImmediateMesh, a: Vector2, b: Vector2, color: Color) -> void:
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(Vector3(a.x, height, a.y))
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(Vector3(b.x, height, b.y))


func _diamond(mesh: ImmediateMesh, center: Vector2, color: Color) -> void:
	var r := marker_radius
	var corners: Array[Vector2] = [center + Vector2(r, 0), center + Vector2(0, r), center + Vector2(-r, 0), center + Vector2(0, -r)]
	for i in corners.size():
		_line(mesh, corners[i], corners[(i + 1) % corners.size()], color)


func _rebind() -> void:
	if is_inside_tree() and not Engine.is_editor_hint():
		markers.bind(selection_events, order_events)
