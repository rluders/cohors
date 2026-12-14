extends GdUnitTestSuite
## M0-08: both spatial adapters pass the same ISpatialAdapter (C-03) contract test.

const EPSILON := 0.0001


## Same calling code for both dimensions: every contract case runs against each adapter.
func _adapters() -> Array:
	var host_2d: Node2D = auto_free(Node2D.new())
	var host_3d: Node3D = auto_free(Node3D.new())
	add_child(host_2d)
	add_child(host_3d)
	host_3d.global_position = Vector3(0.0, 4.5, 0.0)
	return [SpatialAdapter2D.new(host_2d), SpatialAdapter3D.new(host_3d)]


func test_adapters_implement_the_contract() -> void:
	for adapter: RefCounted in _adapters():
		assert_array(SpatialAdapterContract.missing_methods(adapter)).is_empty()
	assert_array(SpatialAdapterContract.missing_methods(RefCounted.new())).has_size(
		SpatialAdapterContract.METHODS.size()
	)


func test_dimension_is_explicit() -> void:
	var adapters := _adapters()
	assert_int(adapters[0].get_dimension()).is_equal(SpatialDimension.DIM_2D)
	assert_int(adapters[1].get_dimension()).is_equal(SpatialDimension.DIM_3D)
	assert_int(SpatialAdapter2D.DIMENSION).is_equal(SpatialDimension.DIM_2D)
	assert_int(SpatialAdapter3D.DIMENSION).is_equal(SpatialDimension.DIM_3D)


func test_position_round_trips_and_moves_the_host() -> void:
	for adapter: RefCounted in _adapters():
		for target: Vector2 in [Vector2(12.5, -3.25), Vector2.ZERO, Vector2(-1000.0, 2048.0)]:
			adapter.set_sim_position(target)
			assert_vector(adapter.get_sim_position()).is_equal_approx(target, Vector2(EPSILON, EPSILON))
	var adapters := _adapters()
	adapters[0].set_sim_position(Vector2(3.0, 4.0))
	assert_vector(adapters[0].get_host().global_position).is_equal_approx(Vector2(3.0, 4.0), Vector2(EPSILON, EPSILON))
	adapters[1].set_sim_position(Vector2(3.0, 4.0))
	assert_vector(adapters[1].get_host().global_position).is_equal_approx(
		Vector3(3.0, 4.5, 4.0), Vector3(EPSILON, EPSILON, EPSILON)
	)


func test_3d_height_is_preserved() -> void:
	var adapter: SpatialAdapter3D = _adapters()[1]
	adapter.apply_transform(Vector2(7.0, -2.0), Vector2(0.0, 1.0))
	assert_float(adapter.get_host().global_position.y).is_equal_approx(4.5, EPSILON)


func test_forward_is_normalized_and_follows_apply_transform() -> void:
	for adapter: RefCounted in _adapters():
		for direction: Vector2 in [Vector2(3.0, 4.0), Vector2(-1.0, 0.0), Vector2(0.0, -0.25), Vector2(-2.0, 2.0)]:
			adapter.apply_transform(Vector2(1.0, 2.0), direction)
			var forward: Vector2 = adapter.get_forward()
			assert_float(forward.length()).is_equal_approx(1.0, EPSILON)
			assert_vector(forward).is_equal_approx(direction.normalized(), Vector2(EPSILON, EPSILON))
			assert_vector(adapter.get_sim_position()).is_equal_approx(Vector2(1.0, 2.0), Vector2(EPSILON, EPSILON))


func test_default_facing() -> void:
	var adapters := _adapters()
	assert_vector(adapters[0].get_forward()).is_equal_approx(Vector2.RIGHT, Vector2(EPSILON, EPSILON))
	# Node3D faces -Z, which is (0, -1) on the (x, z) plane.
	assert_vector(adapters[1].get_forward()).is_equal_approx(Vector2(0.0, -1.0), Vector2(EPSILON, EPSILON))


func test_zero_direction_keeps_facing() -> void:
	for adapter: RefCounted in _adapters():
		adapter.apply_transform(Vector2.ZERO, Vector2(0.0, 1.0))
		adapter.apply_transform(Vector2(5.0, 5.0), Vector2.ZERO)
		assert_vector(adapter.get_forward()).is_equal_approx(Vector2(0.0, 1.0), Vector2(EPSILON, EPSILON))
		assert_vector(adapter.get_sim_position()).is_equal_approx(Vector2(5.0, 5.0), Vector2(EPSILON, EPSILON))


func test_forward_is_zero_safe() -> void:
	var adapters := _adapters()
	# 2D facing ignores scale, so a collapsed or mirrored host still has a unit forward.
	var host_2d := adapters[0].get_host() as Node2D
	host_2d.global_rotation = PI / 2.0
	host_2d.scale = Vector2(0.0, -3.0)
	assert_float(adapters[0].get_forward().length()).is_equal_approx(1.0, EPSILON)
	assert_vector(adapters[0].get_forward()).is_equal_approx(Vector2.DOWN, Vector2(EPSILON, EPSILON))
	# A Node3D looking straight down has no facing on the plane.
	(adapters[1].get_host() as Node3D).global_rotation = Vector3(-PI / 2.0, 0.0, 0.0)
	assert_vector(adapters[1].get_forward()).is_equal(Vector2.ZERO)
