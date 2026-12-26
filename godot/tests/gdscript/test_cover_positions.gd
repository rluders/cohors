extends GdUnitTestSuite
## #452: GDScript finds, claims and re-checks positions in cover through CoverBridge.

const A := 0x0000000100000001
const B := 0x0000000100000002
const WEST := Vector2(2.5, 10.5)
const START := Vector2(13.5, 1.5)

var bridge: CoverBridge


func before_test() -> void:
	bridge = CoverBridge.new()
	bridge.configure(20, 20, 1.0, Vector2.ZERO)
	# A wall along x = 10, y = 6..14: blocked cells are walls of unknown height for cover.
	for y in range(6, 15):
		bridge.set_blocked(Vector2i(10, y), true)
	bridge.commit()


func _request(entity: int) -> Dictionary:
	return {
		"entity": entity, "position": START, "radius": 14.0,
		"threats": PackedVector2Array([WEST]), "threat_heights": PackedFloat32Array([1.0]),
		"cover_height": 1.0,
	}


func test_find_positions_returns_a_cell_behind_the_wall() -> void:
	var r: Dictionary = bridge.find_positions(_request(A))
	assert_str(r["status"]).is_equal("ok")
	var candidates: Array = r["candidates"]
	assert_int(candidates.size()).is_equal(8)
	var best: Dictionary = candidates[0]
	assert_float(best["exposure"]).is_equal(0.0)
	assert_int((best["cell"] as Vector2i).x).is_greater(10)
	assert_bool(r["claimed"]).is_false()
	# The bridge's own cover query agrees.
	var q: Dictionary = bridge.query(WEST, 1.0, best["position"], 1.0, 0.0)
	assert_float(q["exposure"]).is_equal(0.0)


func test_blocked_cells_are_never_returned() -> void:
	var request := _request(A)
	request["max_candidates"] = 400
	var candidates: Array = bridge.find_positions(request)["candidates"]
	assert_int(candidates.size()).is_greater(100)
	for c: Dictionary in candidates:
		var cell: Vector2i = c["cell"]
		assert_bool(cell.x == 10 and cell.y >= 6 and cell.y <= 14).is_false()


func test_claims_keep_two_units_apart() -> void:
	var first := _request(A)
	first["claim"] = true
	var a: Dictionary = bridge.find_positions(first)
	assert_bool(a["claimed"]).is_true()
	var cell: Vector2i = a["candidates"][0]["cell"]
	assert_int(bridge.get_claimant(cell)).is_equal(A)
	assert_bool(bridge.claim(B, cell, 1.0, 0.0)).is_false()
	var b: Dictionary = bridge.find_positions(_request(B))
	for c: Dictionary in b["candidates"]:
		assert_that(c["cell"]).is_not_equal(cell)
	assert_bool(bridge.release(A)).is_true()
	assert_int(bridge.get_claimant(cell)).is_equal(0)
	assert_bool(bridge.get_claim(A).is_empty()).is_true()


func test_check_claim_reports_a_removed_wall() -> void:
	var request := _request(A)
	request["claim"] = true
	bridge.find_positions(request)
	var threats := PackedVector2Array([WEST])
	var heights := PackedFloat32Array([1.0])
	assert_bool(bridge.check_claim(A, threats, heights, 0.0)["protects"]).is_true()
	for y in range(6, 15):
		bridge.set_blocked(Vector2i(10, y), false)
	bridge.commit()
	var check: Dictionary = bridge.check_claim(A, threats, heights, 0.0)
	assert_str(check["status"]).is_equal("ok")
	assert_bool(check["protects"]).is_false()
	assert_float(check["exposure"]).is_equal(1.0)
	assert_str(bridge.check_claim(B, threats, heights, 0.0)["status"]).is_equal("no_claim")


func test_submit_and_process_keep_to_the_budget() -> void:
	for i in range(1, 6):
		assert_bool(bridge.submit(_request(0x0000000100000000 | i))).is_true()
	assert_bool(bridge.submit({"position": START, "radius": 4.0})).is_false() # no entity
	assert_int(bridge.get_pending_count()).is_equal(5)
	var threats := PackedVector2Array([WEST])
	var heights := PackedFloat32Array([1.0])
	var first: Array = bridge.process(threats, heights, 3)
	assert_int(first.size()).is_equal(3)
	assert_int(bridge.get_pending_count()).is_equal(2)
	var rest: Array = bridge.process(threats, heights, 10)
	var cells := {}
	for item: Dictionary in first + rest:
		assert_bool(item["claimed"]).is_true()
		cells[item["candidate"]["cell"]] = item["entity"]
	assert_int(cells.size()).is_equal(5)
	assert_int(bridge.get_claim_count()).is_equal(5)


func test_events_release_claims_and_pending_searches() -> void:
	var channel := EventChannel.new()
	channel.warn_without_listeners = false
	assert_bool(bridge.bind_events(channel)).is_true()
	var request := _request(A)
	request["claim"] = true
	bridge.find_positions(request)
	bridge.submit(_request(B))
	channel.emit(GameEvent.create(GameEvents.ORDER_ISSUED, B))
	assert_int(bridge.get_pending_count()).is_equal(0)
	channel.emit(GameEvent.create(GameEvents.ENTITY_DESPAWNED, A))
	assert_int(bridge.get_claim_count()).is_equal(0)
	bridge.unbind_events()


func test_invalid_requests_are_a_status() -> void:
	assert_str(bridge.find_positions({"radius": 3.0})["status"]).is_equal("invalid_input")
	var far := _request(A)
	far["position"] = Vector2(-5, -5)
	assert_str(bridge.find_positions(far)["status"]).is_equal("out_of_bounds")
	var air := _request(A)
	air["domain"] = &"air"
	assert_str(bridge.find_positions(air)["status"]).is_equal("unknown_domain")


func test_same_input_same_result() -> void:
	var request := _request(A)
	request["max_candidates"] = 40
	assert_that(bridge.find_positions(request)).is_equal(bridge.find_positions(request))


func test_a_movement_domain_has_its_own_walkable_cells() -> void:
	# A "wheeled" domain that cannot enter the columns east of x = 13: its cells there are never returned.
	var cost := PackedInt32Array()
	var elevation := PackedFloat32Array()
	var blocked := PackedByteArray()
	for y in 20:
		for x in 20:
			cost.append(100)
			elevation.append(0.0)
			blocked.append(1 if x == 10 and y >= 6 and y <= 14 or x > 13 else 0)
	var grid := NavigationGridResource.new()
	assert_str(grid.set_cells(20, 20, 1.0, 16, Vector2.ZERO, cost, elevation, blocked)).is_empty()
	assert_bool(bridge.set_domain_grid(&"wheeled", grid)).is_true()
	var request := _request(A)
	request["domain"] = &"wheeled"
	request["max_candidates"] = 400
	var candidates: Array = bridge.find_positions(request)["candidates"]
	assert_int(candidates.size()).is_greater(0)
	for c: Dictionary in candidates:
		assert_int((c["cell"] as Vector2i).x).is_less_equal(13)
	var small := NavigationGridResource.new()
	small.set_cells(4, 4, 1.0, 16, Vector2.ZERO, cost.slice(0, 16), elevation.slice(0, 16), blocked.slice(0, 16))
	assert_bool(bridge.set_domain_grid(&"tiny", small)).is_false() # another layout
