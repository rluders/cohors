extends Node
## MultiMesh presentation demo (M4-05): 1,000 units render from snapshots through one MultiMesh, with no
## per-unit visual node. A 10 Hz fake simulation writes a snapshot (units orbit on a grid of rings);
## the backend is updated every frame with an explicit interpolation alpha. Keys: D despawn a tenth of
## the units, S spawn them again. The 2D and 3D scenes differ only in `dimension`.

const UNIT_COUNT := 1000
const TICK := 0.1

@export_enum("2D:2", "3D:3") var dimension := 2

var feed := MultiMeshFeed.new()
var backend: Node

var _ids := PackedInt64Array()
var _live: Dictionary = {}  # id -> true
var _acc := 0.0
var _t := 0.0
var _label: Label


func _ready() -> void:
	feed.set_team_colors([Color(0.0, 0.61, 0.92), Color(0.92, 0.35, 0.1)])
	for i in UNIT_COUNT:
		_ids.append(EntityId.pack(i, 1))
	if dimension == 3:
		var b3 := MultiMeshPresentation3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3.ONE
		mesh.material = MultiMeshPresentation3D.default_material()
		b3.setup(mesh, feed)
		backend = b3
		var cam := Camera3D.new()
		add_child(cam)
		cam.position = Vector3(0, 60, 40)
		cam.rotation_degrees = Vector3(-60, 0, 0)
		cam.current = true
	else:
		var b2 := MultiMeshPresentation2D.new()
		var mesh2 := QuadMesh.new()
		mesh2.size = Vector2(1, 1)
		b2.setup(mesh2, feed)
		b2.scale = Vector2(6, 6)
		backend = b2
		var cam2 := Camera2D.new()
		add_child(cam2)
	add_child(backend)
	var layer := CanvasLayer.new()
	_label = Label.new()
	layer.add_child(_label)
	add_child(layer)
	_write_tick(_ids)
	_present(1.0)


func _process(delta: float) -> void:
	_acc += delta
	while _acc >= TICK:
		_acc -= TICK
		_t += TICK
		_write_tick(_live_ids())
	_present(_acc / TICK)


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed:
		return
	if key.keycode == KEY_D:
		var gone := _ids.slice(0, UNIT_COUNT / 10)
		feed.begin_tick()
		feed.remove_units(gone)
		feed.commit()
		for id in gone:
			_live.erase(id)
	elif key.keycode == KEY_S:
		_write_tick(_ids.slice(0, UNIT_COUNT / 10))


func _live_ids() -> PackedInt64Array:
	return PackedInt64Array(_live.keys())


func _write_tick(ids: PackedInt64Array) -> void:
	var positions := PackedVector2Array()
	var facing := PackedFloat32Array()
	var teams := PackedInt32Array()
	var radii := PackedFloat32Array()
	var states := PackedInt32Array()
	for id in ids:
		var i := EntityId.index_of(id)
		var ring := 1 + i / 50
		var angle := _t * 0.4 / ring * 4.0 + float(i % 50) / 50.0 * TAU
		positions.append(Vector2(cos(angle), sin(angle)) * ring * 2.0)
		facing.append(-angle)
		teams.append(i & 1)
		radii.append(0.5)
		states.append(0)
		_live[id] = true
	feed.begin_tick()
	feed.set_units(ids, positions, facing, teams, radii, states)
	feed.commit()


func _present(alpha: float) -> void:
	var shown: int = backend.update(alpha)
	_label.text = "%dD MultiMesh: %d instances / %d live, capacity %d, update %d us" % [
		dimension, shown, feed.get_live_count(), backend.capacity, backend.last_update_usec]
