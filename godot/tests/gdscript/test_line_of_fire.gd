extends GdUnitTestSuite
## M8-08: the GDScript facade of the direct-fire query returns the C# outcomes in one batched call.

const CLEAR := 0
const BLOCKED := 1
const INVALID := 2
const OUT_OF_BOUNDS := 3

var lof := LineOfFireBridge.new()


func before_test() -> void:
	lof.Configure(10, 10, Vector2.ZERO, 1.0)


func test_batch_reports_clear_and_blocked_in_input_order() -> void:
	lof.SetOccluder(5, 5, 2.0)
	lof.Commit()
	var starts := PackedVector3Array([Vector3(0.5, 1, 5.5), Vector3(0.5, 1, 2.5), Vector3(0.5, 1, 5.5), Vector3(-1, 1, 5.5)])
	var ends := PackedVector3Array([Vector3(9.5, 1, 5.5), Vector3(9.5, 1, 2.5), Vector3(0.5, 1, NAN), Vector3(9.5, 1, 5.5)])
	var outcomes: PackedInt32Array = lof.QueryBatch(starts, ends)
	assert_array(outcomes).is_equal(PackedInt32Array([BLOCKED, CLEAR, INVALID, OUT_OF_BOUNDS]))


func test_edits_apply_only_at_commit() -> void:
	var s := PackedVector3Array([Vector3(0.5, 1, 5.5)])
	var e := PackedVector3Array([Vector3(9.5, 1, 5.5)])
	lof.SetOccluder(5, 5, 2.0)
	assert_int(lof.QueryBatch(s, e)[0]).is_equal(CLEAR)
	var before: int = lof.GetRevision()
	var rev: int = lof.Commit()
	assert_int(rev).is_not_equal(before)
	assert_int(lof.QueryBatch(s, e)[0]).is_equal(BLOCKED)
	lof.ClearOccluder(5, 5)
	assert_int(lof.QueryBatch(s, e)[0]).is_equal(BLOCKED)
	lof.Commit()
	assert_int(lof.QueryBatch(s, e)[0]).is_equal(CLEAR)
