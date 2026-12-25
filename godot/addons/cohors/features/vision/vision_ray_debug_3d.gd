@tool
@icon("res://addons/cohors/icons/vision_ray_debug.svg")
extends Node3D
class_name VisionRayDebug3D
## Debug overlay (M8-07): draws why one viewer cell does or does not see a target cell under the
## height-aware policy. A line runs from the eye to the target point; every sampled cell gets a short
## vertical bar from its ground (the ray height) up to its occluder top: red when it occludes, green when
## the ray clears it. The first blocking cell gets a yellow marker. Call
## `show_trace(manager.trace_ray(viewer, eye, target), viewer, target)`: the first argument is the
## Dictionary VisionManager.trace_ray() returns, the same data the backend's kernel produces, so the
## overlay cannot disagree with it. The yellow marker is the first cell that actually blocked the ray.

@export var clear_color : Color = Color(0.2, 0.9, 0.3)
@export var blocked_color : Color = Color(0.95, 0.2, 0.2)
@export var first_blocker_color : Color = Color(1.0, 0.9, 0.1)
@export var ray_color : Color = Color(0.3, 0.6, 1.0)
## Side of one vision cell in world units; must match VisionManager.grid_cell_size.
@export var cell_size : float = 1.0

var _mesh_instance : MeshInstance3D
var _mesh : ImmediateMesh

func _ensure_mesh() -> void:
	if _mesh_instance != null:
		return
	_mesh = ImmediateMesh.new()
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.mesh = _mesh
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.no_depth_test = true
	_mesh_instance.material_override = material
	add_child(_mesh_instance)


## Draws `trace` (a VisionGrid.trace_ray() Dictionary) for the viewer/target cells; returns the
## number of sampled cells drawn.
func show_trace(trace : Dictionary, viewer_cell : Vector2i, target_cell : Vector2i) -> int:
	_ensure_mesh()
	_mesh.clear_surfaces()
	if trace.is_empty() or not trace.get("in_bounds", false):
		return 0
	_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	_line(_center(viewer_cell, float(trace["eye_height"])), _center(target_cell, float(trace["target_height"])), ray_color)
	var first : Vector2i = trace["first_blocker"]
	var samples : Array = trace["samples"]
	for sample in samples:
		var cell : Vector2i = sample["cell"]
		var color := blocked_color if sample["occludes"] else clear_color
		_line(_center(cell, float(sample["ray_height"])), _center(cell, float(sample["occluder_top"])), color)
		if cell == first:
			var top := _center(cell, float(sample["occluder_top"]))
			_line(top - Vector3(cell_size * 0.5, 0, 0), top + Vector3(cell_size * 0.5, 0, 0), first_blocker_color)
			_line(top - Vector3(0, 0, cell_size * 0.5), top + Vector3(0, 0, cell_size * 0.5), first_blocker_color)
	_mesh.surface_end()
	return samples.size()


func clear() -> void:
	if _mesh != null:
		_mesh.clear_surfaces()


# Cell (x, y) maps to the XZ plane, height is Y (the 2D XY / 3D XZ convention of the vision grid).
func _center(cell : Vector2i, height : float) -> Vector3:
	return Vector3((cell.x + 0.5) * cell_size, height, (cell.y + 0.5) * cell_size)


func _line(from : Vector3, to : Vector3, color : Color) -> void:
	_mesh.surface_set_color(color)
	_mesh.surface_add_vertex(from)
	_mesh.surface_set_color(color)
	_mesh.surface_add_vertex(to)
