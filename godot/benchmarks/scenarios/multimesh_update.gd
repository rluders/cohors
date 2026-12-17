extends RefCounted
## MultiMesh presentation update benchmark (M4-05): the cost of writing one snapshot into the 2D and
## 3D MultiMesh backends at 1,000, 5,000, and 10,000 units (M7-05), reported separately from navigation and
## simulation. tick() moves 10 % of the units in the snapshot (that cost is `snapshot_write_*`, not
## the presentation) and then updates each backend (`multimesh_update_{2d,3d}_nNNNN`, usec).
## The manifest reports buffer memory per count against the approved per-instance budget. Local only.

const UNIT_COUNTS: Array[int] = [1000, 5000, 10000]
const MOVING_SHARE := 0.1

var _rows := {}  # count -> {feed, b3, b2, ids, positions}
var _timings := {}
var _step := 0
var _error := ""


func get_id() -> String:
	return "multimesh_update"


func get_dimension() -> String:
	return "none"


func get_unit_count() -> int:
	return UNIT_COUNTS[-1]


func setup(root: Node, _seed: int) -> String:
	for count in UNIT_COUNTS:
		var feed := MultiMeshFeed.new()
		var ids := PackedInt64Array()
		var positions := PackedVector2Array()
		var zeros := PackedFloat32Array()
		var teams := PackedInt32Array()
		var radii := PackedFloat32Array()
		for i in count:
			ids.append(EntityId.pack(i, 1))
			positions.append(Vector2(i % 100, i / 100))
			zeros.append(0.0)
			teams.append(i & 1)
			radii.append(0.5)
		var states := PackedInt32Array()
		states.resize(count)
		feed.begin_tick()
		feed.set_units(ids, positions, zeros, teams, radii, states)
		feed.commit()
		var b3 := MultiMeshPresentation3D.new()
		b3.setup(BoxMesh.new(), feed)
		var b2 := MultiMeshPresentation2D.new()
		b2.setup(QuadMesh.new(), feed)
		root.add_child(b3)
		root.add_child(b2)
		_rows[count] = {"feed": feed, "b3": b3, "b2": b2, "ids": ids, "positions": positions,
			"zeros": zeros, "teams": teams, "radii": radii, "states": states}
	return ""


func tick() -> String:
	_timings = {}
	_step += 1
	for count: int in _rows:
		var row: Dictionary = _rows[count]
		var feed: MultiMeshFeed = row["feed"]
		var moving := int(count * MOVING_SHARE)
		var ids := PackedInt64Array()
		var positions := PackedVector2Array()
		var zeros := PackedFloat32Array()
		var teams := PackedInt32Array()
		var radii := PackedFloat32Array()
		var states := PackedInt32Array()
		var all_positions: PackedVector2Array = row["positions"]
		for k in moving:
			var u := (k * 7 + _step * 13) % count
			all_positions[u] += Vector2(0.1, 0.05)
			ids.append(row["ids"][u])
			positions.append(all_positions[u])
			zeros.append(0.0)
			teams.append(u & 1)
			radii.append(0.5)
			states.append(0)
		var started := Time.get_ticks_usec()
		feed.begin_tick()
		feed.set_units(ids, positions, zeros, teams, radii, states)
		feed.commit()
		_timings["snapshot_write_n%05d" % count] = Time.get_ticks_usec() - started
		var n3: int = row["b3"].update(0.5)
		var n2: int = row["b2"].update(0.5)
		_timings["multimesh_update_3d_n%05d" % count] = row["b3"].last_update_usec
		_timings["multimesh_update_2d_n%05d" % count] = row["b2"].last_update_usec
		if n3 != count or n2 != count:
			return "instance count %d/%d differs from live count %d" % [n3, n2, count]
	return ""


func get_system_timings() -> Dictionary:
	return _timings


func get_manifest() -> Dictionary:
	var memory := {}
	var within := true
	for count: int in _rows:
		var b3: MultiMeshPresentation3D = _rows[count]["b3"]
		var b2: MultiMeshPresentation2D = _rows[count]["b2"]
		# MultiMesh buffer + C# staging + packed copy handed to the engine.
		var bytes3 := 3 * b3.buffer_bytes()
		var bytes2 := 3 * b2.buffer_bytes()
		memory["n%05d" % count] = {"3d_bytes": bytes3, "2d_bytes": bytes2, "capacity": b3.capacity}
		within = within and bytes3 / b3.capacity <= MultiMeshCapacity.BUDGET_BYTES_PER_INSTANCE_3D \
			and bytes2 / b2.capacity <= MultiMeshCapacity.BUDGET_BYTES_PER_INSTANCE_2D
	return {"unit_counts": UNIT_COUNTS, "max_instances": MultiMeshCapacity.MAX_INSTANCES,
		"memory": memory, "within_budget": within,
		"note": "multimesh_update_* is presentation only; snapshot_write_* is the simulation-side snapshot write; navigation is not exercised"}


func teardown() -> void:
	for count: int in _rows:
		for key in ["b3", "b2"]:
			var node: Node = _rows[count][key]
			if is_instance_valid(node):
				node.free()
	_rows.clear()
