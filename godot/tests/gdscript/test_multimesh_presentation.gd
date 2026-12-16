extends GdUnitTestSuite
## M4-05: MultiMesh backends (2D and 3D) render from snapshots; instance count equals the live count.

const TEAMS: Array[Color] = [Color.RED, Color.BLUE]

var _feed: MultiMeshFeed
var _root: Node


func before_test() -> void:
	_feed = MultiMeshFeed.new()
	_root = Node.new()
	add_child(_root)


func after_test() -> void:
	_root.free()


func _spawn(from: int, count: int) -> PackedInt64Array:
	var ids := PackedInt64Array()
	var pos := PackedVector2Array()
	var zeros := PackedFloat32Array()
	var teams := PackedInt32Array()
	var radii := PackedFloat32Array()
	for i in count:
		ids.append(EntityId.pack(from + i, 1))
		pos.append(Vector2(from + i, 2.0 * (from + i)))
		zeros.append(0.0)
		teams.append((from + i) & 1)
		radii.append(1.0)
	var states := PackedInt32Array()
	states.resize(count)
	_feed.begin_tick()
	_feed.set_units(ids, pos, zeros, teams, radii, states)
	_feed.commit()
	return ids


func _backends() -> Array:
	var b3 := MultiMeshPresentation3D.new()
	b3.setup(BoxMesh.new(), _feed)
	var b2 := MultiMeshPresentation2D.new()
	b2.setup(QuadMesh.new(), _feed)
	_root.add_child(b3)
	_root.add_child(b2)
	_feed.set_team_colors(TEAMS)
	return [b3, b2]


func test_instance_count_matches_live_count() -> void:
	_spawn(0, 1000)
	for b in _backends():
		assert_int(b.update(1.0)).is_equal(1000)
		assert_int(b.multimesh.visible_instance_count).is_equal(_feed.get_live_count())
		assert_int(b.dropped).is_equal(0)


func test_transforms_and_colors_match_snapshot() -> void:
	_spawn(0, 4)
	var b3: MultiMeshPresentation3D = _backends()[0]
	var b2: MultiMeshPresentation2D = _backends()[1]
	b3.update(1.0)
	b2.update(1.0)
	# 3D layout: 12 transform floats (rows, origin in column 4) + 4 color floats.
	var o3 := 3 * 16
	assert_float(b3.last_buffer[o3 + 3]).is_equal_approx(3.0, 0.001)
	assert_float(b3.last_buffer[o3 + 11]).is_equal_approx(6.0, 0.001)
	assert_float(b3.last_buffer[o3 + 0]).is_equal_approx(1.0, 0.001)
	assert_that(Color(b3.last_buffer[o3 + 12], b3.last_buffer[o3 + 13], b3.last_buffer[o3 + 14], b3.last_buffer[o3 + 15])).is_equal(Color.BLUE)
	# 2D layout: 8 transform floats + 4 color floats.
	var o2 := 2 * 12
	assert_float(b2.last_buffer[o2 + 3]).is_equal_approx(2.0, 0.001)
	assert_float(b2.last_buffer[o2 + 7]).is_equal_approx(4.0, 0.001)
	assert_that(Color(b2.last_buffer[o2 + 8], b2.last_buffer[o2 + 9], b2.last_buffer[o2 + 10], b2.last_buffer[o2 + 11])).is_equal(Color.RED)


func test_despawn_compacts_without_ghosts() -> void:
	var ids := _spawn(0, 10)
	var backends := _backends()
	for b in backends:
		b.update(1.0)
	_feed.begin_tick()
	_feed.remove_units(ids.slice(2, 5))
	_feed.commit()
	for b in backends:
		assert_int(b.update(1.0)).is_equal(7)
	# instance 2 is now the entity that was in slot 5
	assert_float(backends[0].last_buffer[2 * 16 + 3]).is_equal_approx(5.0, 0.001)
	assert_float(backends[1].last_buffer[2 * 12 + 3]).is_equal_approx(5.0, 0.001)


func test_capacity_grows_and_respects_maximum() -> void:
	_spawn(0, 600)
	var b3: MultiMeshPresentation3D = _backends()[0]
	b3.update(1.0)
	assert_int(b3.capacity).is_equal(1024)
	assert_int(b3.grow_count).is_equal(1)
	var capped := MultiMeshPresentation2D.new()
	capped.setup(QuadMesh.new(), _feed, 500)
	_root.add_child(capped)
	assert_int(capped.update(1.0)).is_equal(500)
	assert_int(capped.dropped).is_equal(100)


func test_buffer_memory_within_budget() -> void:
	_spawn(0, 1000)
	var b3: MultiMeshPresentation3D = _backends()[0]
	b3.update(1.0)
	# MultiMesh buffer + C# staging + packed copy
	assert_int(3 * b3.buffer_bytes() / b3.capacity).is_less_equal(MultiMeshCapacity.BUDGET_BYTES_PER_INSTANCE_3D)


func test_demo_scenes_render_1000_units_without_visual_nodes() -> void:
	for path in ["res://demo/multimesh/multimesh_2d.tscn", "res://demo/multimesh/multimesh_3d.tscn"]:
		var scene: Node = load(path).instantiate()
		add_child(scene)
		assert_int(scene.backend.instance_count()).is_equal(1000)
		assert_int(scene.feed.get_live_count()).is_equal(1000)
		# one backend node, no per-unit visuals
		assert_int(scene.get_child_count()).is_less_equal(3)
		scene.free()
