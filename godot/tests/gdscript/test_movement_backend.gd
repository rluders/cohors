extends GdUnitTestSuite
## M3-01: the GDScript-facing MovementBackend (C-09). Packed batches in, packed results out; a batch
## equals the same agents one by one, 2D equals 3D on (x, z), and results are deterministic.

const BACKEND := "res://addons/cohors/dotnet/Movement/MovementBackend.cs"
const SEEK := 1
const ARRIVE := 2
const AGENTS := 400

var _backend: Node


func before_test() -> void:
	_backend = load(BACKEND).new()
	add_child(_backend)
	assert_bool(_backend.prepare(_profile())).is_true()


func after_test() -> void:
	_backend.free()


func _profile() -> MovementProfile:
	var profile := MovementProfile.new()
	profile.max_speed = 4.0
	profile.separation_radius = 1.5
	return profile


## A 20 x 20 grid of agents 1 unit apart, every agent heading for (30, 10), with grid neighbours.
func _batch() -> Dictionary:
	var positions := PackedVector2Array()
	var velocities := PackedVector2Array()
	var targets := PackedVector2Array()
	var modes := PackedByteArray()
	for i in AGENTS:
		positions.append(Vector2(i % 20, i / 20))
		velocities.append(Vector2(0.5, 0.0))
		targets.append(Vector2(30.0, 10.0))
		modes.append(ARRIVE if i % 2 == 0 else SEEK)
	var offsets := PackedInt32Array([0])
	var indices := PackedInt32Array()
	for i in AGENTS:
		for d: int in [-1, 1, -20, 20]:
			var j := i + d
			if j >= 0 and j < AGENTS:
				indices.append(j)
		offsets.append(indices.size())
	var obstacles := PackedFloat32Array([25.0, 10.0, 1.0, 25.0, 4.0, 1.5])
	return {
		positions = positions, velocities = velocities, targets = targets, modes = modes,
		offsets = offsets, indices = indices, obstacles = obstacles,
	}


func _compute_2d(b: Dictionary) -> PackedVector2Array:
	return _backend.compute_desired_velocities_2d(b.positions, b.velocities, b.targets, b.modes, b.offsets, b.indices, b.obstacles)


func test_unprepared_or_invalid_profile_gives_empty_results() -> void:
	var fresh: Node = load(BACKEND).new()
	var empty: PackedVector2Array = fresh.compute_desired_velocities_2d(
		PackedVector2Array([Vector2.ZERO]), PackedVector2Array([Vector2.ZERO]), PackedVector2Array([Vector2.ONE]),
		PackedByteArray([SEEK]), PackedInt32Array(), PackedInt32Array(), PackedFloat32Array())
	assert_int(empty.size()).is_equal(0)
	var bad := _profile()
	bad.max_speed = 0.0
	assert_bool(bad.is_valid()).is_false()
	assert_bool(fresh.prepare(bad)).is_false()
	assert_bool(fresh.prepare(null)).is_false()
	assert_bool(fresh.is_prepared()).is_false()
	fresh.free()


func test_profile_warns_about_impossible_values() -> void:
	var profile := _profile()
	assert_bool(profile.is_valid()).is_true()
	profile.arrival_radius = 0.01
	profile.avoidance_weight = -1.0
	assert_int(profile.get_warnings().size()).is_equal(2)



func test_steering_backend_switch_is_validated_and_managed_is_always_selectable() -> void:
	var profile := _profile()
	profile.steering_backend = 7
	assert_int(profile.get_warnings().size()).is_equal(1)
	assert_bool(_backend.prepare(profile)).is_false()
	profile.steering_backend = MovementProfile.STEERING_MANAGED
	assert_bool(_backend.prepare(profile)).is_true()
	assert_str(_backend.get_steering_backend()).is_equal("managed")
	if not ClassDB.class_exists(&"CohorsSteering"):
		profile.steering_backend = MovementProfile.STEERING_NATIVE
		assert_bool(_backend.prepare(profile)).is_false()
		profile.steering_backend = MovementProfile.STEERING_AUTO
		assert_bool(_backend.prepare(profile)).is_true()
		assert_str(_backend.get_steering_backend()).is_equal("managed")


func test_profile_rejects_non_finite_values_like_the_backend() -> void:
	for property: String in MovementProfile.FIELDS:
		for value: float in [NAN, INF, -INF]:
			var profile := _profile()
			profile.set(property, value)
			assert_int(profile.get_warnings().size()).override_failure_message("%s = %s" % [property, value]).is_equal(1)
			assert_bool(_backend.prepare(profile)).override_failure_message("%s = %s" % [property, value]).is_false()


func test_batch_accepts_many_agents_and_returns_one_velocity_each() -> void:
	var b := _batch()
	var out := _compute_2d(b)
	assert_int(out.size()).is_equal(AGENTS)
	for v in out:
		assert_bool(v.is_finite()).is_true()
		assert_float(v.length()).is_less_equal(4.0 + 1e-4)


func test_batch_equals_single_agent_calls_without_neighbors() -> void:
	var b := _batch()
	b.offsets = PackedInt32Array()
	b.indices = PackedInt32Array()
	var batch := _compute_2d(b)
	for i in range(0, AGENTS, 37):
		var single: PackedVector2Array = _backend.compute_desired_velocities_2d(
			PackedVector2Array([b.positions[i]]), PackedVector2Array([b.velocities[i]]), PackedVector2Array([b.targets[i]]),
			PackedByteArray([b.modes[i]]), PackedInt32Array(), PackedInt32Array(), b.obstacles)
		assert_vector(single[0]).is_equal(batch[i])


func test_results_are_deterministic() -> void:
	var b := _batch()
	var first := _compute_2d(b)
	for run in 3:
		assert_array(_compute_2d(b)).is_equal(first)


func test_3d_matches_2d_on_the_ground_plane() -> void:
	var b := _batch()
	var out_2d := _compute_2d(b)
	var positions := PackedVector3Array()
	var velocities := PackedVector3Array()
	var targets := PackedVector3Array()
	for i in AGENTS:
		positions.append(Vector3(b.positions[i].x, 2.0, b.positions[i].y))
		velocities.append(Vector3(b.velocities[i].x, 0.0, b.velocities[i].y))
		targets.append(Vector3(b.targets[i].x, 0.0, b.targets[i].y))
	var out_3d: PackedVector3Array = _backend.compute_desired_velocities_3d(
		positions, velocities, targets, b.modes, b.offsets, b.indices, b.obstacles)
	assert_int(out_3d.size()).is_equal(AGENTS)
	for i in AGENTS:
		assert_vector(Vector2(out_3d[i].x, out_3d[i].z)).is_equal(out_2d[i])
		assert_float(out_3d[i].y).is_equal(0.0)


func test_arrived_agent_is_still_and_separation_is_symmetric() -> void:
	var out: PackedVector2Array = _backend.compute_desired_velocities_2d(
		PackedVector2Array([Vector2(5, 5), Vector2(5.5, 5)]), PackedVector2Array([Vector2.ZERO, Vector2.ZERO]),
		PackedVector2Array([Vector2(5, 5), Vector2(5.5, 5)]), PackedByteArray([ARRIVE, ARRIVE]),
		PackedInt32Array([0, 1, 2]), PackedInt32Array([1, 0]), PackedFloat32Array())
	assert_float(out[0].x).is_less(0.0)
	assert_vector(out[0] + out[1]).is_equal_approx(Vector2.ZERO, Vector2(1e-5, 1e-5))
	var alone: PackedVector2Array = _backend.compute_desired_velocities_2d(
		PackedVector2Array([Vector2(5, 5)]), PackedVector2Array([Vector2.ZERO]), PackedVector2Array([Vector2(5, 5)]),
		PackedByteArray([ARRIVE]), PackedInt32Array(), PackedInt32Array(), PackedFloat32Array())
	assert_vector(alone[0]).is_equal(Vector2.ZERO)


func test_integrate_moves_toward_the_desired_velocity() -> void:
	var result: Array = _backend.integrate_2d(
		PackedVector2Array([Vector2.ZERO, Vector2(1, 1)]), PackedVector2Array([Vector2.ZERO, Vector2.ZERO]),
		PackedVector2Array([Vector2(4, 0), Vector2.ZERO]), PackedVector2Array([Vector2.UP, Vector2.UP]), 0.1)
	assert_int(result.size()).is_equal(3)
	var positions: PackedVector2Array = result[0]
	var velocities: PackedVector2Array = result[1]
	var facings: PackedVector2Array = result[2]
	# max_acceleration 20 * 0.1 s = 2 units/s of change.
	assert_vector(velocities[0]).is_equal_approx(Vector2(2, 0), Vector2(1e-5, 1e-5))
	assert_vector(positions[0]).is_equal_approx(Vector2(0.2, 0), Vector2(1e-5, 1e-5))
	assert_vector(facings[0]).is_equal_approx(Vector2.RIGHT, Vector2(1e-5, 1e-5))
	assert_vector(positions[1]).is_equal(Vector2(1, 1))
	assert_vector(facings[1]).is_equal(Vector2.UP)
	var result_3d: Array = _backend.integrate_3d(
		PackedVector3Array([Vector3(0, 3, 0)]), PackedVector3Array([Vector3.ZERO]),
		PackedVector3Array([Vector3(4, 0, 0)]), PackedVector3Array([Vector3.FORWARD]), 0.1)
	var positions_3d: PackedVector3Array = result_3d[0]
	assert_vector(positions_3d[0]).is_equal_approx(Vector3(0.2, 3, 0), Vector3(1e-5, 1e-5, 1e-5))


## #342: per-agent limits from attributes. Without a binding, resolve_limits gives the profile values;
## integrate_limited_2d caps each agent at its own limits, and empty limits equal integrate_2d.
func test_limits_come_from_the_profile_or_the_bound_attributes() -> void:
	var entities := PackedInt64Array([1 | (1 << 32), 2 | (1 << 32)])
	assert_array(Array(_backend.resolve_limits(entities))).is_equal([4.0, 20.0, 4.0, 20.0])
	var attributes := AttributeBridge.new()
	assert_str(_backend.bind_attributes(attributes, 0, -1)).is_equal("NotConfigured")
	assert_str(attributes.configure([{"id": 0, "key": "movement_speed", "unit": "m/s", "default": 1.0, "min": 0.0, "max": 100.0}])).is_empty()
	assert_str(_backend.bind_attributes(attributes, 3, -1)).is_equal("UnknownAttribute")
	assert_bool(_backend.has_attributes()).is_false()
	assert_str(_backend.bind_attributes(attributes, 0, -1)).is_empty()
	assert_int(attributes.add_modifier_batch(PackedInt64Array([entities[1]]), 0, 1, 0.25, 1, 0, 0, -1).size()).is_equal(1)
	# The binding survives prepare(); only the second entity has a modifier.
	assert_bool(_backend.prepare(_profile())).is_true()
	assert_array(Array(_backend.resolve_limits(entities))).is_equal([4.0, 20.0, 1.0, 20.0])
	assert_str(_backend.bind_attributes(null, -1, -1)).is_empty()
	assert_array(Array(_backend.resolve_limits(entities))).is_equal([4.0, 20.0, 4.0, 20.0])

	var positions := PackedVector2Array([Vector2.ZERO, Vector2.ZERO])
	var velocities := PackedVector2Array([Vector2(3, 0), Vector2(3, 0)])
	var desired := PackedVector2Array([Vector2(4, 0), Vector2(4, 0)])
	var facings := PackedVector2Array([Vector2.RIGHT, Vector2.RIGHT])
	var limited: Array = _backend.integrate_limited_2d(positions, velocities, desired, facings,
		PackedFloat32Array([4.0, 20.0, 0.0, 20.0]), 0.1)
	assert_vector((limited[1] as PackedVector2Array)[0]).is_equal_approx(Vector2(4, 0), Vector2(1e-5, 1e-5))
	assert_vector((limited[1] as PackedVector2Array)[1]).is_equal(Vector2.ZERO)
	assert_vector((limited[0] as PackedVector2Array)[1]).is_equal(Vector2.ZERO)
	assert_array(_backend.integrate_limited_2d(positions, velocities, desired, facings, PackedFloat32Array(), 0.1)).is_equal(
		_backend.integrate_2d(positions, velocities, desired, facings, 0.1))
	assert_int(_backend.integrate_limited_2d(positions, velocities, desired, facings, PackedFloat32Array([1.0]), 0.1).size()).is_equal(0)
	var result_3d: Array = _backend.integrate_limited_3d(PackedVector3Array([Vector3(0, 2, 0)]), PackedVector3Array([Vector3(3, 0, 0)]),
		PackedVector3Array([Vector3(4, 0, 0)]), PackedVector3Array([Vector3.FORWARD]), PackedFloat32Array([0.0, 20.0]), 0.1)
	assert_vector((result_3d[0] as PackedVector3Array)[0]).is_equal(Vector3(0, 2, 0))


## #342: the stages are linear in max_speed, so scaling a batch computed at the profile speed equals a
## profile with the agent's speed. The MovementSystem relies on this to give each unit its own speed.
func test_desired_velocities_scale_linearly_with_max_speed() -> void:
	var half: Node = load(BACKEND).new()
	add_child(half)
	var profile := _profile()
	profile.max_speed = 2.0
	assert_bool(half.prepare(profile)).is_true()
	var b := _batch()
	var full: PackedVector2Array = _backend.compute_desired_velocities_2d(b.positions, b.velocities, b.targets, b.modes, b.offsets, b.indices, b.obstacles)
	var halved: PackedVector2Array = half.compute_desired_velocities_2d(b.positions, b.velocities, b.targets, b.modes, b.offsets, b.indices, b.obstacles)
	assert_int(halved.size()).is_equal(full.size())
	for i in full.size():
		assert_vector(halved[i]).is_equal_approx(full[i] * 0.5, Vector2(1e-5, 1e-5))
	half.free()


func test_malformed_batches_give_empty_results() -> void:
	var b := _batch()
	var short_modes := PackedByteArray([SEEK])
	assert_int(_backend.compute_desired_velocities_2d(b.positions, b.velocities, b.targets, short_modes, b.offsets, b.indices, b.obstacles).size()).is_equal(0)
	var bad_index := PackedInt32Array(b.indices)
	bad_index[0] = AGENTS
	assert_int(_backend.compute_desired_velocities_2d(b.positions, b.velocities, b.targets, b.modes, b.offsets, bad_index, b.obstacles).size()).is_equal(0)
	var bad_obstacles := PackedFloat32Array([1.0, 2.0])
	assert_int(_backend.compute_desired_velocities_2d(b.positions, b.velocities, b.targets, b.modes, b.offsets, b.indices, bad_obstacles).size()).is_equal(0)
	assert_int(_backend.integrate_2d(b.positions, b.velocities, PackedVector2Array(), b.velocities, 0.1).size()).is_equal(0)


func test_neighbor_lists_match_a_brute_force_search_nearest_first() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var positions := PackedVector2Array()
	for i in 300:
		positions.append(Vector2(rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0)))
	positions.append(positions[0])  # a coincident pair
	var radius := 1.5
	var lists: Array = _backend.neighbor_lists_2d(positions, radius)
	var offsets: PackedInt32Array = lists[0]
	var indices: PackedInt32Array = lists[1]
	assert_int(offsets.size()).is_equal(positions.size() + 1)
	for i in positions.size():
		# Inclusive radius, nearest first, ties by index (the spatial hash order, C-10).
		var expected: Array = []
		for j in positions.size():
			if j != i and positions[i].distance_squared_to(positions[j]) <= radius * radius:
				expected.append(j)
		var origin := positions[i]
		expected.sort_custom(func(a: int, b: int) -> bool:
			var da := origin.distance_squared_to(positions[a])
			var db := origin.distance_squared_to(positions[b])
			return da < db or (da == db and a < b))
		assert_array(Array(indices.slice(offsets[i], offsets[i + 1]))).is_equal(expected)
	# The lists plug straight into the stages.
	var count := positions.size()
	var zeros := PackedVector2Array()
	zeros.resize(count)
	var modes := PackedByteArray()
	modes.resize(count)
	assert_int(_backend.compute_desired_velocities_2d(positions, zeros, zeros, modes, offsets, indices, PackedFloat32Array()).size()).is_equal(count)


func test_neighbor_lists_use_the_spatial_hash_of_the_steering_backend() -> void:
	var positions := PackedVector2Array([Vector2.ZERO, Vector2(0.5, 0.0), Vector2(3.0, 0.0), Vector2(0.2, 0.0)])
	var profile := MovementProfile.new()
	profile.steering_backend = MovementProfile.STEERING_MANAGED
	assert_bool(_backend.prepare(profile)).is_true()
	var managed: Array = _backend.neighbor_lists_2d(positions, 1.0)
	assert_array(Array(managed[0] as PackedInt32Array)).is_equal([0, 2, 4, 4, 6])
	assert_array(Array(managed[1] as PackedInt32Array)).is_equal([3, 1, 3, 0, 0, 1])
	if not ClassDB.class_exists("CohorsSpatialHash"):
		return
	profile.steering_backend = MovementProfile.STEERING_NATIVE
	assert_bool(_backend.prepare(profile)).is_true()
	var native: Array = _backend.neighbor_lists_2d(positions, 1.0)
	assert_array(Array(native[0] as PackedInt32Array)).is_equal(Array(managed[0] as PackedInt32Array))
	assert_array(Array(native[1] as PackedInt32Array)).is_equal(Array(managed[1] as PackedInt32Array))


func test_neighbor_lists_are_empty_without_a_radius_or_a_pair() -> void:
	for lists: Array in [
		_backend.neighbor_lists_2d(PackedVector2Array([Vector2.ZERO, Vector2.ONE]), 0.0),
		_backend.neighbor_lists_2d(PackedVector2Array([Vector2.ZERO]), 2.0),
		_backend.neighbor_lists_2d(PackedVector2Array([Vector2.ZERO, Vector2.ONE]), NAN),
	]:
		assert_int((lists[0] as PackedInt32Array).size()).is_equal(0)
		assert_int((lists[1] as PackedInt32Array).size()).is_equal(0)


## #568: the single native crowd call gives bit for bit what the neighbour query and the steering call
## give in two, for batches that grow, shrink, and hold a position the spatial hash refuses.
func test_the_native_crowd_call_equals_the_neighbour_query_plus_steering() -> void:
	if not ClassDB.class_exists(&"CohorsSteering"):
		return
	var native: Object = ClassDB.instantiate(&"CohorsSteering")
	if not native.has_method(&"compute_crowd_velocities_2d"):
		return  # an extension built before #568: the C# fallback runs instead
	var profile := _profile()
	profile.steering_backend = MovementProfile.STEERING_NATIVE
	assert_bool(_backend.prepare(profile)).is_true()
	assert_bool(native.configure(profile.max_speed, profile.arrival_radius, profile.arrival_tolerance, profile.agent_radius,
		profile.separation_radius, profile.separation_weight, profile.avoidance_lookahead, profile.avoidance_weight)).is_true()
	var rng := RandomNumberGenerator.new()
	rng.seed = 568
	var obstacles := PackedFloat32Array([3.0, 3.0, 1.0])
	for count: int in [300, 40, 300, 2, 1]:
		var positions := PackedVector2Array()
		var velocities := PackedVector2Array()
		var targets := PackedVector2Array()
		var modes := PackedByteArray()
		for i in count:
			positions.append(Vector2(rng.randf_range(0.0, 12.0), rng.randf_range(0.0, 12.0)))
			velocities.append(Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)))
			targets.append(Vector2(rng.randf_range(0.0, 12.0), rng.randf_range(0.0, 12.0)))
			modes.append(i % 3)
		if count == 40:
			positions[7] = positions[3]
			positions[9] = Vector2(NAN, 0.0)
		var rows: Array = _backend.neighbor_lists_2d(positions, profile.separation_radius)
		var offsets: PackedInt32Array = rows[0]
		var expected: PackedVector2Array = _backend.compute_desired_velocities_2d(positions, velocities, targets, modes, offsets, rows[1], obstacles)
		var actual: PackedVector2Array = native.compute_crowd_velocities_2d(positions, velocities, targets, modes, obstacles)
		assert_int(actual.size()).is_equal(count)
		assert_bool(actual.to_byte_array() == expected.to_byte_array()).override_failure_message("a crowd of %d differs" % count).is_true()
		for i in count:
			assert_int(native.get_crowd_neighbor_count(i)).is_equal(offsets[i + 1] - offsets[i] if count > 1 else 0)
	assert_int(native.get_crowd_neighbor_count(-1)).is_equal(0)
	assert_int(native.get_crowd_neighbor_count(99)).is_equal(0)
