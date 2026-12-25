@icon("res://addons/cohors/icons/multimesh_presentation.svg")
class_name MultiMeshPresentation3D
extends MultiMeshInstance3D
## MultiMesh crowd backend for 3D (C-14, M4-05): thousands of units, one node, one batch per update.
##
## Reads the committed snapshot through a MultiMeshFeed (C-13) and writes every instance transform
## and team color with a single `multimesh.buffer` assignment. Interpolation uses the alpha passed to
## update(); frame time is never read. Instances are compacted: instance i < visible_instance_count
## is the i-th live entity in slot order, so a despawn leaves no ghost. Never writes simulation data.
##
## Material contract: per-instance team color is the MultiMesh instance COLOR. The default material
## sets `vertex_color_use_as_albedo`; a game's own material or shader must read COLOR (in a shader,
## multiply ALBEDO by COLOR). Hidden units (visual state bit 0) get a zero-scale transform.
## Meshes are authored with unit radius; the snapshot radius is the instance scale.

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
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = instance_mesh
	multimesh = mm
	capacity = 0
	_resize(MultiMeshCapacity.grown(0, 0, max_instances))


## Material that renders the per-instance team color as albedo.
static func default_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	return material


## Writes the current snapshot at `alpha` (0..1). Returns the number of visible instances.
func update(alpha: float) -> int:
	var started := Time.get_ticks_usec()
	var live := _feed.get_live_count()
	if live > capacity and capacity < max_instances:
		_resize(MultiMeshCapacity.grown(capacity, live, max_instances))
		grow_count += 1
	last_buffer = _feed.pack_3d(alpha, capacity)
	multimesh.buffer = last_buffer
	dropped = _feed.get_last_dropped()
	multimesh.visible_instance_count = mini(live, capacity)
	last_update_usec = Time.get_ticks_usec() - started
	return multimesh.visible_instance_count


func instance_count() -> int:
	return multimesh.visible_instance_count


func buffer_bytes() -> int:
	return capacity * 16 * 4


func _resize(new_capacity: int) -> void:
	multimesh.instance_count = new_capacity  # resets the buffer; update() rewrites all of it
	capacity = new_capacity
