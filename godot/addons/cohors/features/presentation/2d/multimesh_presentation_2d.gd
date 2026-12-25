@icon("res://addons/cohors/icons/multimesh_presentation.svg")
class_name MultiMeshPresentation2D
extends MultiMeshInstance2D
## MultiMesh crowd backend for 2D (C-14, M4-05): same contract as MultiMeshPresentation3D.
##
## Simulation (x, y) maps to 2D (x, y); facing is the 2D rotation; the snapshot radius is the scale
## (meshes are authored with unit radius). Team color is the per-instance COLOR, which the canvas
## item shader multiplies into the modulate by default; a custom CanvasItem shader must read COLOR.
## Hidden units (visual state bit 0) get a zero-scale transform. See MultiMeshPresentation3D.

var max_instances := MultiMeshCapacity.MAX_INSTANCES
var capacity := 0
var last_update_usec := 0
var grow_count := 0
var dropped := 0
## The last packed buffer handed to the MultiMesh (read-only; for tests and tooling).
var last_buffer := PackedFloat32Array()

var _feed: MultiMeshFeed


func setup(instance_mesh: Mesh, feed: MultiMeshFeed, limit := MultiMeshCapacity.MAX_INSTANCES) -> void:
	_feed = feed
	max_instances = clampi(limit, 1, MultiMeshCapacity.MAX_INSTANCES)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_2D
	mm.use_colors = true
	mm.mesh = instance_mesh
	multimesh = mm
	capacity = 0
	_resize(MultiMeshCapacity.grown(0, 0, max_instances))


func update(alpha: float) -> int:
	var started := Time.get_ticks_usec()
	var live := _feed.get_live_count()
	if live > capacity and capacity < max_instances:
		_resize(MultiMeshCapacity.grown(capacity, live, max_instances))
		grow_count += 1
	last_buffer = _feed.pack_2d(alpha, capacity)
	multimesh.buffer = last_buffer
	dropped = _feed.get_last_dropped()
	multimesh.visible_instance_count = mini(live, capacity)
	last_update_usec = Time.get_ticks_usec() - started
	return multimesh.visible_instance_count


func instance_count() -> int:
	return multimesh.visible_instance_count


func buffer_bytes() -> int:
	return capacity * 12 * 4


func _resize(new_capacity: int) -> void:
	multimesh.instance_count = new_capacity
	capacity = new_capacity
