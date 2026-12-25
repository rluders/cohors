@tool
@icon("res://addons/cohors/icons/path_scatter.svg")
class_name PathScatter3D
extends Node3D
## Places copies of a scene along its parent Path3D (#46): fence posts, trees, rocks.
##
## Add it as a child of a Path3D and set `scene`. The copies are real child nodes of this node,
## saved with the scene. They are regenerated, deterministically from the settings and the seed,
## whenever the path's curve or a setting changes; hand edits to a generated copy are lost on the
## next regeneration, so press "Bake" first: it moves the copies under the Path3D, keeping their
## global transforms, and removes this node (one undoable editor action).
##
## At runtime the node generates its copies in _ready when it has none, so procedural maps can
## build a path in code and add a PathScatter3D to it.
##
## Placements are computed in the Path3D's local space, in metres along the baked curve. Aligned
## copies stay upright: their -Z axis (Godot's forward) turns to the path's horizontal tangent.

enum Mode {
	## One copy every `spacing` metres from the start offset to the end offset.
	SPACING,
	## `count` copies spread evenly from the start offset to the end offset, both ends included.
	COUNT,
}

## Metadata key on every generated copy; regeneration removes only children that carry it.
const GENERATED_META := &"_path_scatter_generated"
const EPSILON := 0.0001
## The most copies one node places, so a tiny spacing on a long path cannot stall the editor.
const MAX_COPIES := 10000
# Half the distance between the two samples that give the path tangent, in metres.
const TANGENT_STEP := 0.05

@export_tool_button("Regenerate", "Reload") var regenerate_action := regenerate
@export_tool_button("Bake", "Bake") var bake_action := bake

## The scene to place along the path.
@export var scene: PackedScene:
	set(value):
		scene = value
		_settings_changed()
@export var mode := Mode.SPACING:
	set(value):
		mode = value
		_settings_changed()
## Metres between two copies (SPACING mode).
@export_range(0.01, 1000.0, 0.01, "or_greater", "suffix:m") var spacing := 2.0:
	set(value):
		spacing = value
		_settings_changed()
## Number of copies (COUNT mode).
@export_range(0, 10000, 1, "or_greater") var count := 10:
	set(value):
		count = value
		_settings_changed()
## Metres of path left empty at the start.
@export_range(0.0, 1000.0, 0.01, "or_greater", "suffix:m") var start_offset := 0.0:
	set(value):
		start_offset = value
		_settings_changed()
## Metres of path left empty at the end.
@export_range(0.0, 1000.0, 0.01, "or_greater", "suffix:m") var end_offset := 0.0:
	set(value):
		end_offset = value
		_settings_changed()
## Turn each copy's -Z axis to the path's horizontal direction; off keeps the scene's rotation.
@export var align_to_path := true:
	set(value):
		align_to_path = value
		_settings_changed()

@export_group("Randomness")
## Seed of every random value below; the same seed and settings always give the same copies.
@export var random_seed := 0:
	set(value):
		random_seed = value
		_settings_changed()
## Each copy turns around its up axis by a random angle in [-random_yaw, random_yaw] degrees.
@export_range(0.0, 180.0, 0.1, "suffix:°") var random_yaw := 0.0:
	set(value):
		random_yaw = value
		_settings_changed()
## Each copy moves by a random amount in [-x, x], [-y, y], [-z, z] metres along its own axes
## (with align_to_path, x is across the path and z along it).
@export var random_offset := Vector3.ZERO:
	set(value):
		random_offset = value
		_settings_changed()
## Each copy gets a uniform scale in [x, y] (x is the minimum, y the maximum).
@export var random_scale := Vector2.ONE:
	set(value):
		random_scale = value
		_settings_changed()

@export_group("Ground snap")
## Cast a ray down from each placement and put the copy on the first collider hit.
@export var snap_to_ground := false:
	set(value):
		snap_to_ground = value
		_settings_changed()
@export_flags_3d_physics var ground_collision_mask := 1:
	set(value):
		ground_collision_mask = value
		_settings_changed()
## The ray starts this far above the placement and ends this far below it.
@export_range(0.0, 1000.0, 0.1, "or_greater", "suffix:m") var ground_ray_length := 50.0:
	set(value):
		ground_ray_length = value
		_settings_changed()

var _regenerate_queued := false


## The offsets in metres along a path of `length` metres where copies go, in order. Empty when
## the offsets leave no room or the settings place nothing. On a closed path the last offset is
## dropped when it would land on the first one. At most MAX_COPIES offsets are returned.
static func placement_offsets(length: float, placement_mode: Mode, step: float, copies: int,
		start: float, end: float, closed := false) -> PackedFloat32Array:
	var offsets := PackedFloat32Array()
	var from := maxf(start, 0.0)
	var to := length - maxf(end, 0.0)
	if to < from - EPSILON:
		return offsets
	var span := maxf(to - from, 0.0)
	var wraps := closed and start <= 0.0 and end <= 0.0 and length > EPSILON
	if placement_mode == Mode.SPACING:
		if step <= 0.0:
			return offsets
		var n := int(floor(span / step + EPSILON)) + 1
		if wraps and n > 1 and absf((n - 1) * step - length) < EPSILON * maxf(1.0, length):
			n -= 1
		for i in mini(n, MAX_COPIES):
			offsets.append(minf(from + i * step, to))
		return offsets
	if copies <= 0:
		return offsets
	if copies == 1:
		offsets.append(from)
		return offsets
	var gap := length / copies if wraps else span / (copies - 1)
	for i in mini(copies, MAX_COPIES):
		offsets.append(minf(from + i * gap, to))
	return offsets


func _ready() -> void:
	set_notify_local_transform(true)
	if generated_nodes().is_empty():
		regenerate()


func _enter_tree() -> void:
	var path := get_parent() as Path3D
	if path != null and not path.curve_changed.is_connected(_settings_changed):
		path.curve_changed.connect(_settings_changed)


func _exit_tree() -> void:
	var path := get_parent() as Path3D
	if path != null and path.curve_changed.is_connected(_settings_changed):
		path.curve_changed.disconnect(_settings_changed)


func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		_settings_changed()


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if not get_parent() is Path3D:
		warnings.append("PathScatter3D places copies along its parent: make it a child of a Path3D.")
	if scene == null:
		warnings.append("Set scene to the scene to place.")
	if mode == Mode.SPACING and spacing <= 0.0:
		warnings.append("Spacing must be greater than 0.")
	if random_scale.x > random_scale.y:
		warnings.append("random_scale.x (minimum) is greater than random_scale.y (maximum).")
	return warnings


## The children this node generated (the ones carrying GENERATED_META), in child order.
func generated_nodes() -> Array[Node]:
	var nodes: Array[Node] = []
	for child in get_children():
		if child.has_meta(GENERATED_META):
			nodes.append(child)
	return nodes


## The transform of every copy in the parent Path3D's local space, in path order. Empty when the
## parent is not a Path3D or its curve has fewer than two points.
func placement_transforms() -> Array[Transform3D]:
	var transforms: Array[Transform3D] = []
	var path := get_parent() as Path3D
	if path == null or path.curve == null or path.curve.point_count < 2:
		return transforms
	var curve := path.curve
	var length := curve.get_baked_length()
	var offsets := placement_offsets(length, mode, spacing, count, start_offset, end_offset,
		curve.closed)
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	var space: PhysicsDirectSpaceState3D = null
	if snap_to_ground and path.is_inside_tree():
		space = path.get_world_3d().direct_space_state
	for offset in offsets:
		# Draw every random value for every copy, so changing one range never reshuffles the others.
		var yaw := deg_to_rad(rng.randf_range(-random_yaw, random_yaw))
		var jitter := Vector3(rng.randf_range(-random_offset.x, random_offset.x),
			rng.randf_range(-random_offset.y, random_offset.y),
			rng.randf_range(-random_offset.z, random_offset.z))
		var size := rng.randf_range(random_scale.x, random_scale.y)
		var basis := Basis.IDENTITY
		if align_to_path:
			var direction := curve.sample_baked(minf(offset + TANGENT_STEP, length), true) \
				- curve.sample_baked(maxf(offset - TANGENT_STEP, 0.0), true)
			direction.y = 0.0
			if direction.length_squared() > EPSILON * EPSILON:
				basis = Basis.looking_at(direction, Vector3.UP)
		basis = Basis(Vector3.UP, yaw) * basis
		var origin := curve.sample_baked(offset, true) + basis * jitter
		if space != null:
			origin = _ground_point(path, space, origin)
		transforms.append(Transform3D(basis.scaled_local(Vector3.ONE * size), origin))
	return transforms


## Replaces the generated children with fresh copies of `scene` at placement_transforms(), and
## returns the new copies. Children that this node did not generate are kept. Deterministic: the
## same path and settings give the same copies, so undoing a setting or curve edit restores them.
func regenerate() -> Array[Node]:
	_regenerate_queued = false
	for node in generated_nodes():
		remove_child(node)
		node.queue_free()
	var placed: Array[Node] = []
	if scene == null:
		return placed
	var to_local := transform.affine_inverse()
	var scene_owner := _scene_owner()
	var index := 0
	for placement in placement_transforms():
		var node := scene.instantiate()
		if node is Node3D:
			(node as Node3D).transform = to_local * placement
		node.name = "%s%d" % [node.name, index]
		node.set_meta(GENERATED_META, true)
		add_child(node)
		node.owner = scene_owner
		placed.append(node)
		index += 1
	return placed


## Moves the generated copies under the parent Path3D (keeping their global transforms), makes
## them plain nodes, and removes this node; returns the copies. In the editor this is one undoable
## action of the EditorUndoRedoManager; pass an UndoRedo (or EditorUndoRedoManager) to record it
## there instead. Without one the node is freed.
func bake(undo_redo: Object = null) -> Array[Node]:
	var path := get_parent()
	var nodes := generated_nodes()
	if path == null:
		return nodes
	if undo_redo == null:
		undo_redo = _editor_undo_redo()
	var path_owner := owner
	if undo_redo == null:
		for node in nodes:
			_move_copy(node, path, path_owner, false)
		path.remove_child(self)
		queue_free()
		return nodes
	var own := owner
	undo_redo.create_action("Bake PathScatter3D")
	for node in nodes:
		_record(undo_redo, true, self, &"_move_copy", [node, path, path_owner, false])
	_record(undo_redo, true, path, &"remove_child", [self])
	# Freed with the history once the bake can no longer be undone.
	undo_redo.add_undo_reference(self)
	_record(undo_redo, false, path, &"add_child", [self])
	_record(undo_redo, false, path, &"move_child", [self, get_index()])
	_record(undo_redo, false, self, &"set_owner", [own])
	for node in nodes:
		_record(undo_redo, false, self, &"_move_copy", [node, self, path_owner, true])
	undo_redo.commit_action()
	return nodes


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


func _move_copy(node: Node, parent: Node, new_owner: Node, generated: bool) -> void:
	if node is Node3D:
		var global := (node as Node3D).global_transform
		node.get_parent().remove_child(node)
		parent.add_child(node, true)
		(node as Node3D).global_transform = global
	else:
		node.get_parent().remove_child(node)
		parent.add_child(node, true)
	node.owner = new_owner
	if generated:
		node.set_meta(GENERATED_META, true)
	else:
		node.remove_meta(GENERATED_META)


func _settings_changed() -> void:
	update_configuration_warnings()
	if not is_node_ready() or _regenerate_queued:
		return
	_regenerate_queued = true
	_regenerate_deferred.call_deferred()


func _regenerate_deferred() -> void:
	if _regenerate_queued and is_inside_tree():
		regenerate()
	_regenerate_queued = false


func _scene_owner() -> Node:
	if owner != null:
		return owner
	return self if Engine.is_editor_hint() else null


func _ground_point(path: Path3D, space: PhysicsDirectSpaceState3D, local_point: Vector3) -> Vector3:
	var point := path.global_transform * local_point
	var query := PhysicsRayQueryParameters3D.create(point + Vector3.UP * ground_ray_length,
		point - Vector3.UP * ground_ray_length, ground_collision_mask)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return local_point
	return path.global_transform.affine_inverse() * (hit["position"] as Vector3)


# The editor's undo manager when running in the editor; null in a game. Looked up by name so the
# script still compiles in exported games, where editor classes do not exist.
static func _editor_undo_redo() -> Object:
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return null
	return Engine.get_singleton(&"EditorInterface").get_editor_undo_redo()
