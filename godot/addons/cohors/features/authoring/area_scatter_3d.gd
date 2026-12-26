@tool
@icon("res://addons/cohors/icons/area_scatter.svg")
class_name AreaScatter3D
extends Node3D
## Scatters ground cover (grass, rocks, trees, debris) over an area with MultiMesh (#379).
##
## The area is a rectangle or a polygon on this node's local XZ plane. Each AreaScatterLayer places
## seeded instances of its meshes at a density, with a least spacing, random yaw and scale, an
## optional mask texture, and an optional filter on walkable or blocked navigation cells. Exclusion
## rectangles and circles (grown by a margin) stay empty. The same settings and seeds always give the
## same instances.
##
## The output is one MultiMeshInstance3D per layer, mesh and chunk (chunk_size metres square), so
## the renderer culls a large map chunk by chunk. They are internal children that are not saved with
## the scene: the node regenerates them in _ready and whenever a setting changes. Press "Bake" to
## keep them as plain, saved MultiMeshInstance3D nodes under the parent and remove this node (one
## undoable editor action). At runtime, clear_area() removes the instances inside a rectangle, under
## a new building for example; a regeneration brings them back.
##
## A layer with a navigation filter places nothing while neither navigation_grid nor the runtime at
## navigation_runtime_path has a grid. The node then watches for one each frame and regenerates once
## when it first appears (a runtime that gets its Grid late, a grid filled after _ready), keeping what
## clear_area() removed before that; in a game it pushes one warning if the grid is still missing on
## the first frame. Later cell changes do not regenerate: call clear_area() under a new building, or
## regenerate().

## Emitted after every regeneration with the number of instances placed and whether a limit
## (max_instances or MAX_CANDIDATES) cut the placement short.
signal generated(instance_count: int, capped: bool)

enum AreaShape {
	## A size.x by size.y rectangle centred on the node.
	RECTANGLE,
	## The polygon's points, on the node's local XZ plane (x, z).
	POLYGON,
}

## Metadata key on every generated MultiMeshInstance3D.
const GENERATED_META := &"_area_scatter_generated"
# Metadata keys on a generated MultiMeshInstance3D: the Rect2 (local x, z) around its instance
# origins, and a CPU copy of its MultiMesh buffer (the renderer's copy may not be readable: the
# headless renderer keeps none, and reading it back from the GPU stalls).
const _BOUNDS_META := &"_area_scatter_bounds"
const _BUFFER_META := &"_area_scatter_buffer"
## The highest max_instances accepts.
const MAX_INSTANCES := 500000
## The most candidates one layer draws, so a huge density on a large area cannot stall the editor.
const MAX_CANDIDATES := 2000000
# Floats per instance in a MultiMesh buffer with TRANSFORM_3D and no colour or custom data.
const _FLOATS := 12

@export_tool_button("Regenerate", "Reload") var regenerate_action := regenerate
@export_tool_button("Bake", "Bake") var bake_action := bake

@export var shape := AreaShape.RECTANGLE:
	set(value):
		shape = value
		_settings_changed()
## The rectangle's size in metres (x along X, y along Z), centred on the node (RECTANGLE).
@export var size := Vector2(20.0, 20.0):
	set(value):
		size = value
		_settings_changed()
## The polygon on the local XZ plane, each point (x, z) in metres (POLYGON).
@export var polygon := PackedVector2Array():
	set(value):
		polygon = value
		_settings_changed()
## The layers, placed in order.
@export var layers: Array[AreaScatterLayer] = []:
	set(value):
		for layer in layers:
			if layer != null and layer.changed.is_connected(_settings_changed):
				layer.changed.disconnect(_settings_changed)
		layers = value
		for layer in layers:
			if layer != null and not layer.changed.is_connected(_settings_changed):
				layer.changed.connect(_settings_changed)
		_settings_changed()
## The side in metres of the square chunks the instances are grouped in; 0 makes one chunk.
@export_range(0.0, 1000.0, 0.5, "or_greater", "suffix:m") var chunk_size := 32.0:
	set(value):
		chunk_size = value
		_settings_changed()
## The most instances this node places, over all layers; later candidates are dropped.
@export_range(0, MAX_INSTANCES, 1) var max_instances := 50000:
	set(value):
		max_instances = value
		_settings_changed()

@export_group("Exclusions")
## Rectangles on the local XZ plane (position x, z and size) that stay empty.
@export var exclusion_rects: Array[Rect2] = []:
	set(value):
		exclusion_rects = value
		_settings_changed()
## Circles on the local XZ plane that stay empty, each (x, z, radius) in metres.
@export var exclusion_circles := PackedVector3Array():
	set(value):
		exclusion_circles = value
		_settings_changed()
## Metres every exclusion grows by.
@export_range(0.0, 100.0, 0.1, "or_greater", "suffix:m") var exclusion_margin := 0.0:
	set(value):
		exclusion_margin = value
		_settings_changed()

@export_group("Navigation")
## The baked NavigationGridResource that layers with a navigation filter read.
@export var navigation_grid: Resource:
	set(value):
		navigation_grid = value
		_settings_changed()
## An optional NavigationGridRuntime; when it has a grid, its live state is read instead.
@export var navigation_runtime_path: NodePath:
	set(value):
		navigation_runtime_path = value
		_settings_changed()

var _instance_count := 0
var _capped := false
var _regenerate_queued := false
# Set while a layer filters on navigation cells and no grid was there at the last regeneration.
var _waiting_for_navigation := false
var _warned_no_navigation := false
# The rectangles clear_area() removed since the last regeneration (world XZ plane). The automatic
# regeneration when a late grid arrives clears them again, so it never brings back cleared cover.
var _cleared: Array[Rect2] = []
# Set for the length of one regeneration: where navigation cells are read, and their states.
var _nav_source: Object
var _nav_size := Vector2i.ZERO
var _nav_cache := {}
var _to_global := Transform3D.IDENTITY


func _ready() -> void:
	set_notify_transform(true)
	regenerate()


# Runs only while _waiting_for_navigation: one cheap has_grid() check per frame.
func _process(_delta: float) -> void:
	if not _waiting_for_navigation:
		set_process(false)
	elif _has_navigation():
		_regenerate(_cleared.duplicate())
	elif not _warned_no_navigation and not Engine.is_editor_hint():
		_warned_no_navigation = true
		push_warning("AreaScatter3D %s: a layer filters on navigation cells, but neither navigation_grid nor navigation_runtime_path has a grid; it places nothing until one does." % get_path())


func _notification(what: int) -> void:
	# Navigation cells are read in world space, so moving the node changes what they allow. Entering
	# the tree (undoing a bake, for example) also sends this notification without a move: compare
	# with the transform of the last generation, so restored chunks are not regenerated away.
	if what == NOTIFICATION_TRANSFORM_CHANGED and _uses_navigation() \
			and (global_transform if is_inside_tree() else transform) != _to_global:
		_settings_changed()


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if shape == AreaShape.POLYGON and polygon.size() < 3:
		warnings.append("The polygon needs at least 3 points.")
	if layers.is_empty():
		warnings.append("Add an AreaScatterLayer to layers.")
	for i in layers.size():
		var layer := layers[i]
		if layer == null:
			continue
		if layer.valid_meshes().is_empty():
			warnings.append("Layer %d has no mesh." % i)
		if layer.random_scale.x > layer.random_scale.y:
			warnings.append("Layer %d: random_scale.x (minimum) is greater than random_scale.y (maximum)." % i)
		if layer.navigation_filter != AreaScatterLayer.NavigationFilter.ANY and navigation_runtime_path.is_empty() and not _has_navigation():
			warnings.append("Layer %d filters on navigation cells: set navigation_grid or navigation_runtime_path (it places nothing until then)." % i)
	if _capped:
		warnings.append("Placement stopped at a limit (max_instances or MAX_CANDIDATES): %d instances placed." % _instance_count)
	return warnings


## The number of instances placed by the last regeneration, minus those clear_area() removed.
func instance_count() -> int:
	return _instance_count


## Whether the last regeneration stopped at max_instances or at MAX_CANDIDATES.
func is_capped() -> bool:
	return _capped


## The area's bounding rectangle on the local XZ plane (x, z).
func area_bounds() -> Rect2:
	if shape == AreaShape.RECTANGLE:
		return Rect2(-size * 0.5, size).abs()
	if polygon.size() < 3:
		return Rect2()
	var bounds := Rect2(polygon[0], Vector2.ZERO)
	for point in polygon:
		bounds = bounds.expand(point)
	return bounds


## Whether a local XZ point (x, z) is inside the area.
func has_point(point: Vector2) -> bool:
	if shape == AreaShape.RECTANGLE:
		return area_bounds().has_point(point)
	return polygon.size() >= 3 and Geometry2D.is_point_in_polygon(point, polygon)


## Whether a local XZ point (x, z) is inside an exclusion grown by exclusion_margin.
func is_excluded(point: Vector2) -> bool:
	for rect in exclusion_rects:
		if rect.abs().grow(exclusion_margin).has_point(point):
			return true
	for circle in exclusion_circles:
		var radius := circle.z + exclusion_margin
		if point.distance_squared_to(Vector2(circle.x, circle.y)) < radius * radius:
			return true
	return false


## The generated MultiMeshInstance3D nodes (internal children carrying GENERATED_META), in order.
func generated_nodes() -> Array[Node]:
	var nodes: Array[Node] = []
	for child in get_children(true):
		if child.has_meta(GENERATED_META):
			nodes.append(child)
	return nodes


## Every instance transform, in this node's local space, in generated-node order. After a bake
## the generated nodes are gone, so this is empty.
func instance_transforms() -> Array[Transform3D]:
	var transforms: Array[Transform3D] = []
	for node in generated_nodes():
		var buffer: PackedFloat32Array = node.get_meta(_BUFFER_META, PackedFloat32Array())
		for at in range(0, buffer.size(), _FLOATS):
			transforms.append(Transform3D(
				Vector3(buffer[at], buffer[at + 4], buffer[at + 8]),
				Vector3(buffer[at + 1], buffer[at + 5], buffer[at + 9]),
				Vector3(buffer[at + 2], buffer[at + 6], buffer[at + 10]),
				Vector3(buffer[at + 3], buffer[at + 7], buffer[at + 11])))
	return transforms


## Replaces the generated MultiMeshInstance3D nodes with fresh ones and returns the number of
## instances placed. Deterministic: the same settings and seeds give the same instances.
func regenerate() -> int:
	return _regenerate([])


# A regeneration that clears `keep_cleared` again before it reports: the automatic one when a late
# grid arrives passes what clear_area() removed so far; regenerate() passes nothing.
func _regenerate(keep_cleared: Array[Rect2]) -> int:
	_regenerate_queued = false
	_cleared.clear()
	for node in generated_nodes():
		remove_child(node)
		node.queue_free()
	_instance_count = 0
	_capped = false
	_prepare_navigation()
	var budget := clampi(max_instances, 0, MAX_INSTANCES)
	for layer_index in layers.size():
		var layer := layers[layer_index]
		if layer == null:
			continue
		var chunks := _place_layer(layer, budget - _instance_count)
		var meshes := layer.valid_meshes()
		for key: Vector3i in chunks:
			var transforms: Array = chunks[key]
			_add_chunk(layer, layer_index, meshes[key.x], key, transforms)
			_instance_count += transforms.size()
	_waiting_for_navigation = _uses_navigation() and _nav_source == null
	set_process(_waiting_for_navigation)
	_nav_source = null
	_nav_cache.clear()
	for rect in keep_cleared:
		clear_area(rect)
	update_configuration_warnings()
	generated.emit(_instance_count, _capped)
	return _instance_count


## Removes every instance whose origin lies inside `rect`, a rectangle on the world XZ plane
## (x, z), as NavigationGridRuntime.clear_area() takes it; returns how many were removed. A
## MultiMeshInstance3D left empty is freed. regenerate() brings the instances back; the automatic
## regeneration when a late navigation grid arrives keeps them cleared.
func clear_area(rect: Rect2) -> int:
	var area := rect.abs()
	_cleared.append(area)
	var to_global := global_transform if is_inside_tree() else transform
	var removed := 0
	for node in generated_nodes():
		var instance := node as MultiMeshInstance3D
		var multimesh := instance.multimesh
		var local: Rect2 = instance.get_meta(_BOUNDS_META, Rect2())
		var aabb := to_global * AABB(Vector3(local.position.x, 0.0, local.position.y),
			Vector3(local.size.x, 0.0, local.size.y))
		if not Rect2(aabb.position.x, aabb.position.z, aabb.size.x, aabb.size.z).intersects(area, true):
			continue
		var buffer: PackedFloat32Array = instance.get_meta(_BUFFER_META, PackedFloat32Array())
		var kept := PackedFloat32Array()
		for at in range(0, buffer.size(), _FLOATS):
			var origin := to_global * Vector3(buffer[at + 3], buffer[at + 7], buffer[at + 11])
			if area.has_point(Vector2(origin.x, origin.z)):
				continue
			kept.append_array(buffer.slice(at, at + _FLOATS))
		var left := kept.size() / _FLOATS
		if kept.size() == buffer.size():
			continue
		removed += (buffer.size() - kept.size()) / _FLOATS
		if left == 0:
			remove_child(instance)
			instance.queue_free()
			continue
		multimesh.instance_count = left
		multimesh.buffer = kept
		instance.set_meta(_BUFFER_META, kept)
	_instance_count -= removed
	return removed


## Moves the generated MultiMeshInstance3D nodes under the parent (keeping their global transforms),
## makes them plain saved nodes, and removes this node; returns them. In the editor this is one
## undoable action of the EditorUndoRedoManager; pass an UndoRedo (or EditorUndoRedoManager) to
## record it there instead. Without one the node is freed.
func bake(undo_redo: Object = null) -> Array[Node]:
	var parent := get_parent()
	var nodes := generated_nodes()
	if parent == null:
		return nodes
	if undo_redo == null:
		undo_redo = _editor_undo_redo()
	var parent_owner := owner
	if undo_redo == null:
		for node in nodes:
			_move_instance(node, parent, parent_owner, {})
		parent.remove_child(self)
		queue_free()
		return nodes
	undo_redo.create_action("Bake AreaScatter3D")
	var metadata := nodes.map(_generated_metadata)
	for node in nodes:
		_record(undo_redo, true, self, &"_move_instance", [node, parent, parent_owner, {}])
	_record(undo_redo, true, parent, &"remove_child", [self])
	# Freed with the history once the bake can no longer be undone.
	undo_redo.add_undo_reference(self)
	_record(undo_redo, false, parent, &"add_child", [self])
	_record(undo_redo, false, parent, &"move_child", [self, get_index()])
	_record(undo_redo, false, self, &"set_owner", [owner])
	for i in nodes.size():
		_record(undo_redo, false, self, &"_move_instance", [nodes[i], self, null, metadata[i]])
	undo_redo.commit_action()
	return nodes


# Places one layer and returns its instances grouped by Vector3i(mesh index, chunk x, chunk z),
# each an Array of local Transform3D. At most `budget` instances.
func _place_layer(layer: AreaScatterLayer, budget: int) -> Dictionary:
	var chunks := {}
	var meshes := layer.valid_meshes()
	var bounds := area_bounds()
	if meshes.is_empty() or layer.density <= 0.0 or not bounds.has_area():
		return chunks
	var uses_navigation := layer.navigation_filter != AreaScatterLayer.NavigationFilter.ANY
	if uses_navigation and _nav_source == null:
		return chunks
	var mask: Image = null
	if layer.mask_texture != null:
		mask = layer.mask_texture.get_image()
		if mask == null:
			return chunks  # A NoiseTexture2D still generating; its `changed` regenerates.
		if mask.is_compressed():
			mask = mask.duplicate()
			mask.decompress()
	var wanted := layer.density * bounds.get_area()
	var candidates := int(minf(wanted, MAX_CANDIDATES))
	if wanted > MAX_CANDIDATES:
		_capped = true
	var spacing := layer.min_spacing
	var spacing_squared := spacing * spacing
	var occupied := {}
	var rng := RandomNumberGenerator.new()
	rng.seed = layer.random_seed
	var placed := 0
	for i in candidates:
		# Draw every random value for every candidate, so a mask, an exclusion or a range change
		# never reshuffles the other instances.
		var point := Vector2(rng.randf_range(bounds.position.x, bounds.end.x),
			rng.randf_range(bounds.position.y, bounds.end.y))
		var yaw := deg_to_rad(rng.randf_range(-layer.random_yaw, layer.random_yaw))
		var scale_factor := rng.randf_range(layer.random_scale.x, layer.random_scale.y)
		var mesh_index := rng.randi() % meshes.size()
		if not has_point(point) or is_excluded(point):
			continue
		if mask != null and _mask_value(mask, bounds, point) < layer.mask_threshold:
			continue
		var cell := Vector2i.ZERO
		if spacing > 0.0:
			cell = Vector2i(floori(point.x / spacing), floori(point.y / spacing))
			if _too_close(occupied, cell, point, spacing_squared):
				continue
		if uses_navigation and not _navigation_allows(point, layer.navigation_filter):
			continue
		if placed >= budget:
			_capped = true
			break
		if spacing > 0.0:
			if not occupied.has(cell):
				occupied[cell] = []
			(occupied[cell] as Array).append(point)
		var key := Vector3i(mesh_index, 0, 0)
		if chunk_size > 0.0:
			key.y = floori((point.x - bounds.position.x) / chunk_size)
			key.z = floori((point.y - bounds.position.y) / chunk_size)
		if not chunks.has(key):
			chunks[key] = []
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3.ONE * scale_factor)
		(chunks[key] as Array).append(Transform3D(basis, Vector3(point.x, 0.0, point.y)))
		placed += 1
	return chunks


func _add_chunk(layer: AreaScatterLayer, layer_index: int, mesh: Mesh, key: Vector3i, transforms: Array) -> void:
	var buffer := PackedFloat32Array()
	buffer.resize(transforms.size() * _FLOATS)
	var at := 0
	var bounds := Rect2((transforms[0] as Transform3D).origin.x, (transforms[0] as Transform3D).origin.z, 0, 0)
	for placement: Transform3D in transforms:
		var b := placement.basis
		var o := placement.origin
		bounds = bounds.expand(Vector2(o.x, o.z))
		buffer[at] = b.x.x
		buffer[at + 1] = b.y.x
		buffer[at + 2] = b.z.x
		buffer[at + 3] = o.x
		buffer[at + 4] = b.x.y
		buffer[at + 5] = b.y.y
		buffer[at + 6] = b.z.y
		buffer[at + 7] = o.y
		buffer[at + 8] = b.x.z
		buffer[at + 9] = b.y.z
		buffer[at + 10] = b.z.z
		buffer[at + 11] = o.z
		at += _FLOATS
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	multimesh.instance_count = transforms.size()
	multimesh.buffer = buffer
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = multimesh
	instance.name = "Layer%d_Mesh%d_Chunk%d_%d" % [layer_index, key.x, key.y, key.z]
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if layer.cast_shadows \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.set_meta(GENERATED_META, true)
	instance.set_meta(_BOUNDS_META, bounds)
	instance.set_meta(_BUFFER_META, buffer)
	add_child(instance, false, INTERNAL_MODE_BACK)


static func _too_close(occupied: Dictionary, cell: Vector2i, point: Vector2, spacing_squared: float) -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var bucket: Variant = occupied.get(cell + Vector2i(dx, dy))
			if bucket == null:
				continue
			for other: Vector2 in bucket:
				if other.distance_squared_to(point) < spacing_squared:
					return true
	return false


# The mask's red channel at a local point, with the texture stretched over the area's bounds.
static func _mask_value(mask: Image, bounds: Rect2, point: Vector2) -> float:
	var uv := (point - bounds.position) / bounds.size
	var x := clampi(int(uv.x * mask.get_width()), 0, mask.get_width() - 1)
	var y := clampi(int(uv.y * mask.get_height()), 0, mask.get_height() - 1)
	return mask.get_pixel(x, y).r


func _uses_navigation() -> bool:
	for layer in layers:
		if layer != null and layer.navigation_filter != AreaScatterLayer.NavigationFilter.ANY:
			return true
	return false


func _runtime() -> Node:
	if navigation_runtime_path.is_empty() or not is_inside_tree():
		return null
	var runtime := get_node_or_null(navigation_runtime_path)
	return runtime if runtime != null and runtime.has_grid() else null


func _has_navigation() -> bool:
	return not _navigation_source().is_empty()


# [source, grid]: where navigation cells are read (the runtime, else navigation_grid) and the baked grid
# that gives its size; empty when neither has a grid. The runtime counts only while its own Grid still
# has data, so the per-frame check and the regeneration always agree (#440).
func _navigation_source() -> Array:
	var runtime := _runtime()
	if runtime != null:
		var runtime_grid: Resource = runtime.get("Grid")
		if runtime_grid != null and runtime_grid.has_grid():
			return [runtime, runtime_grid]
	if navigation_grid != null and navigation_grid.has_grid():
		return [navigation_grid, navigation_grid]
	return []


func _prepare_navigation() -> void:
	_nav_source = null
	_nav_cache.clear()
	_to_global = global_transform if is_inside_tree() else transform
	var source := _navigation_source()
	if source.is_empty():
		return
	_nav_source = source[0]
	var grid: Resource = source[1]
	_nav_size = Vector2i(grid.width_cells(), grid.height_cells())


# Whether the navigation cell under a local point passes the filter; cells outside the grid never do.
func _navigation_allows(point: Vector2, filter: AreaScatterLayer.NavigationFilter) -> bool:
	var world := _to_global * Vector3(point.x, 0.0, point.y)
	var cell: Vector2i = _nav_source.world_to_cell(Vector2(world.x, world.z))
	if cell.x < 0 or cell.y < 0 or cell.x >= _nav_size.x or cell.y >= _nav_size.y:
		return false
	var blocked: Variant = _nav_cache.get(cell)
	if blocked == null:
		blocked = _nav_source.is_blocked(cell) if _nav_source is Node else _nav_source.is_blocked(cell.x, cell.y)
		_nav_cache[cell] = blocked
	return blocked if filter == AreaScatterLayer.NavigationFilter.BLOCKED else not blocked


# UndoRedo takes a bound Callable; EditorUndoRedoManager takes the object, method, and arguments.
static func _record(undo_redo: Object, is_do: bool, object: Object, method: StringName, args: Array) -> void:
	if undo_redo is UndoRedo:
		var callable := Callable(object, method).bindv(args)
		if is_do:
			(undo_redo as UndoRedo).add_do_method(callable)
		else:
			(undo_redo as UndoRedo).add_undo_method(callable)
		return
	undo_redo.callv(&"add_do_method" if is_do else &"add_undo_method", [object, method] + args)


# The metadata a generated node carries, so undoing a bake can give it back.
static func _generated_metadata(node: Node) -> Dictionary:
	var metadata := {}
	for key in [GENERATED_META, _BOUNDS_META, _BUFFER_META]:
		metadata[key] = node.get_meta(key)
	return metadata


# Baked (empty `metadata`): a plain saved sibling of this node, without the generated metadata.
# Unbaked (undo): an internal, unsaved child of this node with `metadata` back. The node keeps its
# place in the world either way (this node's transform moves onto it, or off it).
func _move_instance(node: Node3D, parent: Node, new_owner: Node, metadata: Dictionary) -> void:
	node.get_parent().remove_child(node)
	if not metadata.is_empty():
		node.transform = transform.affine_inverse() * node.transform
		parent.add_child(node, false, INTERNAL_MODE_BACK)
		for key: StringName in metadata:
			node.set_meta(key, metadata[key])
	else:
		node.transform = transform * node.transform
		parent.add_child(node, true)
		for key in [GENERATED_META, _BOUNDS_META, _BUFFER_META]:
			node.remove_meta(key)
	node.owner = new_owner


func _settings_changed() -> void:
	update_configuration_warnings()
	if not is_node_ready() or _regenerate_queued:
		return
	_regenerate_queued = true
	_regenerate_deferred.call_deferred()


func _regenerate_deferred() -> void:
	if _regenerate_queued and is_inside_tree():
		# While a filtered layer still waits for its grid, a move or a setting change keeps what
		# clear_area() removed, so the late-grid regeneration can clear it again; regenerate() resets.
		var keep: Array[Rect2] = []
		if _waiting_for_navigation:
			keep = _cleared.duplicate()
		_regenerate(keep)
	_regenerate_queued = false


# The editor's undo manager when running in the editor; null in a game. Looked up by name so the
# script still compiles in exported games, where editor classes do not exist.
static func _editor_undo_redo() -> Object:
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return null
	return Engine.get_singleton(&"EditorInterface").get_editor_undo_redo()
