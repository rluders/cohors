extends GdUnitTestSuite
## M4-01: the GDScript facade submits packed arrays and reads a snapshot handle, without a scene.

var _sim: SimulationFacade


func before_test() -> void:
	_sim = SimulationFacade.new()


func after_test() -> void:
	_sim.free()


func test_create_order_step_and_read_positions() -> void:
	var ids := _sim.create_units(PackedVector2Array([Vector2(0, 0), Vector2(0, 10)]))
	assert_int(ids.size()).is_equal(2)
	assert_bool(_sim.submit_moves(ids, PackedVector2Array([Vector2(40, 0), Vector2(40, 10)]))).is_true()
	for i in 30:
		_sim.step_once()
	var snapshot := _sim.get_snapshot()
	assert_int(snapshot.get_tick()).is_equal(30)
	assert_int(snapshot.get_count()).is_equal(2)
	assert_int(snapshot.get_ids()[0]).is_equal(ids[0])
	assert_bool(snapshot.get_positions()[0].x > 1.0).is_true()
	assert_bool(snapshot.get_positions()[1].x > 1.0).is_true()


func test_mismatched_batches_are_rejected() -> void:
	var ids := _sim.create_units(PackedVector2Array([Vector2.ZERO]))
	assert_bool(_sim.submit_moves(ids, PackedVector2Array())).is_false()


func test_the_snapshot_is_a_copy() -> void:
	var ids := _sim.create_units(PackedVector2Array([Vector2.ZERO]))
	var before := _sim.get_snapshot()
	_sim.submit_moves(ids, PackedVector2Array([Vector2(50, 0)]))
	_sim.step_once()
	assert_vector(before.get_positions()[0]).is_equal(Vector2.ZERO)


func test_the_snapshot_is_plain_gdscript_data_and_repeated_reads_agree() -> void:
	var ids := _sim.create_units(PackedVector2Array([Vector2.ZERO, Vector2(0, 10)]))
	_sim.submit_moves(ids, PackedVector2Array([Vector2(40, 0), Vector2(40, 10)]))
	_sim.step_once()
	for i in 500:
		var snapshot := _sim.get_snapshot()
		assert_int(snapshot.get_count()).is_equal(2)
		assert_int(snapshot.get_tick()).is_equal(1)
		assert_int(snapshot.get_velocities().size()).is_equal(2)
	assert_object(_sim.get_snapshot().get_script()).is_equal(SimulationSnapshot)
