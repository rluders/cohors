extends Node
## Line-of-fire demo (M8-08): one shooter, two enemies it can SEE. The enemy behind the wall is visible
## but obstructed; the other is visible and clear. Visibility is never an input to the query. Press
## space to destroy the wall: the change is staged immediately but only becomes authoritative at the
## next tick commit. Same script for 2D and 3D; only `dimension` differs. Nothing here applies damage.

const TICK := 1.0 / 30.0
const CELL := 1.0
const WALL_CELL := Vector2i(5, 5)

@export_enum("2D:2", "3D:3") var dimension := 2

var lof := LineOfFireBridge.new()
var _scale := 1.0
var _origin := Vector3.ZERO
var _acc := 0.0
var _wall_destroyed := false
var _wall_pending := false
var _shooter := Vector3(0.5, 1.0, 5.5)
var _targets := PackedVector3Array([Vector3(9.5, 1.0, 5.5), Vector3(9.5, 1.0, 1.5)])
var _outcomes := PackedInt32Array([0, 0])
var _root: Node
var _label := Label.new()
var _wall_node: Node
var _target_nodes: Array[Node] = []


func _ready() -> void:
	lof.Configure(10, 10, Vector2.ZERO, CELL)
	lof.SetOccluder(WALL_CELL.x, WALL_CELL.y, 2.0)
	lof.Commit()
	_root = Node3D.new() if dimension == 3 else Node2D.new()
	add_child(_root)
	if dimension == 3:
		var cam := Camera3D.new()
		add_child(cam)
		cam.position = Vector3(5, 14, 11)
		cam.rotation_degrees = Vector3(-60, 0, 0)
	else:
		_scale = 40.0
		_origin = Vector3(300, 0, 100)
	_wall_node = _make_marker(Vector3(WALL_CELL.x + 0.5, 1.0, WALL_CELL.y + 0.5), Color.GRAY, 1.0)
	_make_marker(_shooter, Color.CORNFLOWER_BLUE, 0.6)
	for t in _targets:
		_target_nodes.append(_make_marker(t, Color.RED, 0.6))
	var layer := CanvasLayer.new()
	layer.add_child(_label)
	add_child(layer)
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_SPACE:
		destroy_wall()


## Destroy the wall: staged now, authoritative at the next tick commit.
func destroy_wall() -> void:
	if _wall_destroyed:
		return
	_wall_destroyed = true
	_wall_pending = true
	lof.ClearOccluder(WALL_CELL.x, WALL_CELL.y)


func _process(delta: float) -> void:
	_acc += delta
	while _acc >= TICK:
		_acc -= TICK
		_tick()


func _tick() -> void:
	if _wall_pending:
		_wall_pending = false
		lof.Commit()
		if is_instance_valid(_wall_node):
			_wall_node.queue_free()
	_refresh()


func _refresh() -> void:
	# One batch for every shooter/target pair, against the last committed revision.
	_outcomes = lof.QueryBatch(PackedVector3Array([_shooter, _shooter]), _targets)
	var names := ["clear", "blocked"]
	_label.text = "revision %d  behind wall: %s  open ground: %s  (both visible; space destroys the wall)" % [
		lof.GetRevision(), names[mini(_outcomes[0], 1)], names[mini(_outcomes[1], 1)]]


func _make_marker(world: Vector3, color: Color, size: float) -> Node:
	if dimension == 3:
		var m := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3.ONE * size
		m.mesh = box
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED # no light in this scene
		m.material_override = mat
		m.position = world
		_root.add_child(m)
		return m
	var r := ColorRect.new()
	r.color = color
	r.size = Vector2.ONE * size * _scale
	r.position = Vector2(_origin.x + world.x * _scale, _origin.y + world.z * _scale) - r.size / 2.0
	_root.add_child(r)
	return r
