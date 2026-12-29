extends GdUnitTestSuite
## M10-02: GDScript authors an ability definition and handler; C# owns the tick-owned runtime.

const OWNER := 1 | (1 << 32)
const ENEMY := 9 | (1 << 32)

var runs: Array = []


func _handler(owner: int, kind: int, target: int, x: float, y: float, tick: int, payload) -> Dictionary:
	runs.append([owner, target, tick, payload])
	return {"ok": true, "reason": "", "payload": "done"}


func _make() -> AbilityRuntimeBridge:
	runs.clear()
	var bridge := AbilityRuntimeBridge.new()
	bridge.set_target_states(
		PackedInt64Array([OWNER, ENEMY]),
		PackedFloat32Array([0, 0, 0, 0, 1, TargetLayers.GROUND, 3, 4, 0, 1, 1, TargetLayers.AIR]))
	bridge.register_ability(
		{"id": "bolt", "target_kind": 2, "target_rule": 0, "range": 5.0, "cooldown_ticks": 3, "payload": "cfg"},
		_handler)
	return bridge


func test_activation_runs_handler_once_at_the_tick_and_reports_one_batch() -> void:
	var bridge := _make()
	var slot: int = bridge.grant(OWNER, "bolt")
	bridge.submit(OWNER, slot, 2, ENEMY, 0.0, 0.0)
	assert_int(runs.size()).is_equal(0)
	bridge.tick(1)
	assert_int(runs.size()).is_equal(1)
	assert_that(runs[0][3]).is_equal("cfg")
	var results: Array = bridge.drain_results()
	assert_int(results.size()).is_equal(1)
	assert_str(results[0]["outcome"]).is_equal("Succeeded")
	assert_that(results[0]["payload"]).is_equal("done")


func test_cooldown_counts_ticks_and_invalid_target_does_not_start_it() -> void:
	var bridge := _make()
	var slot: int = bridge.grant(OWNER, "bolt")
	bridge.submit(OWNER, slot, 2, 77 | (1 << 32), 0.0, 0.0)
	bridge.tick(1)
	assert_int(bridge.get_cooldown_remaining(OWNER, slot)).is_equal(0)
	assert_str(bridge.drain_results()[0]["outcome"]).is_equal("TargetMissing")
	bridge.submit(OWNER, slot, 2, ENEMY, 0.0, 0.0)
	bridge.submit(OWNER, slot, 2, ENEMY, 0.0, 0.0)
	bridge.tick(2)
	var results: Array = bridge.drain_results()
	assert_str(results[0]["outcome"]).is_equal("Succeeded")
	assert_str(results[1]["outcome"]).is_equal("OnCooldown")
	assert_int(runs.size()).is_equal(1)


func test_target_layers_filter_entity_targets() -> void:
	var bridge := _make()  # ENEMY is on the air layer
	bridge.register_ability({"id": "net", "target_kind": 2, "range": 5.0, "target_layers": TargetLayers.MASK_GROUND}, _handler)
	bridge.register_ability({"id": "flak", "target_kind": 2, "range": 5.0, "target_layers": TargetLayers.MASK_AIR}, _handler)
	bridge.submit(OWNER, bridge.grant(OWNER, "net"), 2, ENEMY, 0.0, 0.0)
	bridge.submit(OWNER, bridge.grant(OWNER, "flak"), 2, ENEMY, 0.0, 0.0)
	bridge.tick(1)
	var results: Array = bridge.drain_results()
	assert_str(results[0]["outcome"]).is_equal("TargetLayer")
	assert_str(results[0]["reason"]).is_equal("target_layer")
	assert_str(results[1]["outcome"]).is_equal("Succeeded")
	assert_int(runs.size()).is_equal(1)


func test_target_states_need_six_floats_per_id() -> void:
	var bridge := AbilityRuntimeBridge.new()
	assert_bool(bridge.set_target_states(PackedInt64Array([OWNER]), PackedFloat32Array([0, 0, 0, 0, 1]))).is_false()
	assert_bool(bridge.set_target_states(PackedInt64Array([OWNER]), PackedFloat32Array([0, 0, 0, 0, 1, 0]))).is_true()


func test_get_slots_lists_slots_in_order_after_grant_revoke_and_duplicates() -> void:
	var bridge := _make()
	bridge.register_ability({"id": "blink", "target_kind": 3, "max_charges": 2, "charge_recharge_ticks": 5}, _handler)
	bridge.register_ability({"id": "aura", "target_kind": 0, "passive": true}, _handler)
	assert_array(bridge.get_slots(OWNER)).is_empty()
	var bolt: int = bridge.grant(OWNER, "bolt")
	var blink: int = bridge.grant(OWNER, "blink")
	var aura: int = bridge.grant(OWNER, "aura")
	# A second slot of an ability needs grant_duplicate.
	assert_int(bridge.grant(OWNER, "bolt")).is_equal(-1)
	var bolt_again: int = bridge.grant_duplicate(OWNER, "bolt")
	assert_array(bridge.get_slots(OWNER)).is_equal([
		{"slot": bolt, "ability_id": "bolt", "target_kind": 2, "passive": false, "cooldown_remaining": 0, "charges": 0, "cooldown_ticks": 3, "max_charges": 0},
		{"slot": blink, "ability_id": "blink", "target_kind": 3, "passive": false, "cooldown_remaining": 0, "charges": 2, "cooldown_ticks": 0, "max_charges": 2},
		{"slot": aura, "ability_id": "aura", "target_kind": 0, "passive": true, "cooldown_remaining": 0, "charges": 0, "cooldown_ticks": 0, "max_charges": 0},
		{"slot": bolt_again, "ability_id": "bolt", "target_kind": 2, "passive": false, "cooldown_remaining": 0, "charges": 0, "cooldown_ticks": 3, "max_charges": 0},
	])
	# Cooldowns and charges are the live values.
	bridge.submit(OWNER, bolt, 2, ENEMY, 0.0, 0.0)
	bridge.submit(OWNER, blink, 3, EntityId.INVALID, 1.0, 1.0)
	bridge.tick(1)
	var slots: Array = bridge.get_slots(OWNER)
	assert_int(slots[0]["cooldown_remaining"]).is_equal(bridge.get_cooldown_remaining(OWNER, bolt))
	assert_int(slots[0]["cooldown_remaining"]).is_greater(0)
	assert_int(slots[1]["charges"]).is_equal(1)
	assert_int(slots[3]["cooldown_remaining"]).is_equal(0)
	# A revoked slot is left out; the others keep their slot numbers.
	assert_bool(bridge.revoke_slot(OWNER, blink)).is_true()
	var ids: Array = bridge.get_slots(OWNER).map(func(s: Dictionary) -> int: return s["slot"])
	assert_array(ids).contains_exactly([bolt, aura, bolt_again])
	# Unknown and removed owners have no slots.
	assert_array(bridge.get_slots(ENEMY)).is_empty()
	bridge.remove_owner(OWNER)
	assert_array(bridge.get_slots(OWNER)).is_empty()



## #415: `ticked` follows every tick, after its cooldowns changed, so a HUD reads the slots then.
func test_ticked_fires_after_each_tick_with_the_new_cooldowns() -> void:
	var bridge := _make()
	var slot: int = bridge.grant(OWNER, "bolt")
	var seen: Array = []
	var on_ticked := func(tick: int) -> void: seen.append([tick, bridge.get_cooldown_remaining(OWNER, slot)])
	bridge.ticked.connect(on_ticked)
	bridge.submit(OWNER, slot, 2, ENEMY, 0.0, 0.0)
	bridge.tick(1)
	bridge.tick(2)
	bridge.ticked.disconnect(on_ticked)
	assert_array(seen).is_equal([[1, 3], [2, 2]])


## #415: is_casting while a cast runs, and set_cooldown_remaining moves a slot's cooldown to a new owner.
func test_is_casting_and_set_cooldown_remaining() -> void:
	var bridge := _make()
	bridge.register_ability({"id": "channel", "target_kind": 0, "cast_ticks": 3}, _handler)
	var slot: int = bridge.grant(OWNER, "channel")
	assert_bool(bridge.is_casting(OWNER)).is_false()
	bridge.submit(OWNER, slot, 0, EntityId.INVALID, 0.0, 0.0)
	bridge.tick(1)
	assert_bool(bridge.is_casting(OWNER)).is_true()
	for tick in range(2, 6):
		bridge.tick(tick)
	assert_bool(bridge.is_casting(OWNER)).is_false()
	var bolt: int = bridge.grant(OWNER, "bolt")
	assert_bool(bridge.set_cooldown_remaining(OWNER, bolt, 2)).is_true()
	assert_int(bridge.get_cooldown_remaining(OWNER, bolt)).is_equal(2)
	assert_bool(bridge.set_cooldown_remaining(OWNER, bolt, -4)).is_true()
	assert_int(bridge.get_cooldown_remaining(OWNER, bolt)).is_equal(0)
	assert_bool(bridge.set_cooldown_remaining(ENEMY, 0, 2)).is_false()

func _reserve(_owner: int, _ability_id: String, _cost: Variant) -> int:
	return 1


func _commit(_reservation: int) -> void:
	pass


func _release(_reservation: int) -> void:
	pass


# #492: the handler and the cost callables are kept and called later, so a lambda is refused.
func test_lambda_handler_and_cost_callables_are_refused() -> void:
	var bridge := AbilityRuntimeBridge.new()
	var handler := func(_o: int, _k: int, _t: int, _x: float, _y: float, _tick: int, _p: Variant) -> Dictionary: return {}
	assert_error(func() -> void: assert_bool(bridge.register_ability({"id": "zap", "target_kind": 0}, handler)).is_false()) \
		.is_push_error("AbilityRuntimeBridge.register_ability: the handler must be a bound method on a live object, "
		+ "such as effects.cast; a GDScript lambda or a callable without a valid object cannot be called later, so "
		+ "it is refused")
	assert_int(bridge.grant(OWNER, "zap")).is_less(0)
	var commit := func(_r: int) -> void: pass
	assert_error(func() -> void: assert_bool(bridge.set_cost_callables(_reserve, commit, _release)).is_false()) \
		.is_push_error("AbilityRuntimeBridge.set_cost_callables: the commit callable must be a bound method on a live "
		+ "object, such as economy.commit; a GDScript lambda or a callable without a valid object cannot be called "
		+ "later, so it is refused")
	assert_bool(bridge.set_cost_callables(_reserve, _commit, _release)).is_true()
	assert_bool(bridge.register_ability({"id": "zap", "target_kind": 0}, _handler)).is_true()
