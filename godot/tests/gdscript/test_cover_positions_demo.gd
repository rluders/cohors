extends GdUnitTestSuite
## #452: in the cover positions demo, every unit ends in a cell of its own that hides it from both threats, in 2D and
## 3D; a destroyed wall or a moved flank threat makes the exposed units give up their cells and find new ones.

const SCENES := ["res://demo/cover_positions/cover_positions_2d.tscn", "res://demo/cover_positions/cover_positions_3d.tscn"]


func _settle(demo: Node) -> void:
	for i in 200:
		demo.step()


func _assert_all_covered(demo: Node, path: String) -> Dictionary:
	var cells := {}
	for id: int in demo.units:
		var claim: Dictionary = demo.bridge.get_claim(id)
		assert_bool(claim.is_empty()).override_failure_message("%s: unit without a claim" % path).is_false()
		cells[claim["cell"]] = id
		var check: Dictionary = demo.bridge.check_claim(id, demo._threats(), demo._heights(), demo.MAX_EXPOSURE)
		assert_bool(check["protects"]).override_failure_message("%s: claim %s exposed" % [path, claim["cell"]]).is_true()
		assert_vector(demo.positions[id]).is_equal(Vector2(claim["cell"]) + Vector2(0.5, 0.5))
	assert_int(cells.size()).is_equal(demo.units.size())
	return cells


func test_units_take_cover_and_move_when_it_fails() -> void:
	for path: String in SCENES:
		var demo: Node = load(path).instantiate()
		demo.set_physics_process(false)
		add_child(demo)
		_settle(demo)
		var before := _assert_all_covered(demo, path)
		# Destroy the wall in front of the first unit: its cell stops protecting it.
		var id: int = demo.units[0]
		var cell: Vector2i = demo.bridge.get_claim(id)["cell"]
		for wall: Vector2i in demo.LOW_WALLS:
			if absi(wall.y - cell.y) <= 1 and wall.x > cell.x and wall.x - cell.x <= 2:
				demo.toggle_wall(wall)
		_settle(demo)
		var after := _assert_all_covered(demo, path)
		assert_that(demo.bridge.get_claim(id)["cell"]).is_not_equal(cell)
		# Move the flank threat to the south: the answer changes again, still one cell per unit.
		demo.set_flank_threat(Vector2(20.5, 14.5))
		_settle(demo)
		var flanked := _assert_all_covered(demo, path)
		assert_bool(flanked.keys() != before.keys() or flanked.keys() != after.keys()).is_true()
		demo.queue_free()
		await get_tree().process_frame
