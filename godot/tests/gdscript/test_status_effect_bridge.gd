extends GdUnitTestSuite
## #389: GDScript registers StatusEffectData, applies, removes, dispels and ticks effects through
## StatusEffectBridge; the C# StatusEffectSystem owns the lifecycle and the modifiers go into an AttributeBridge.

const TARGET := 1 | (1 << 32)
const SOURCE := 2 | (1 << 32)
const OTHER := 3 | (1 << 32)
const BASE := 10.0
const OP_ADD := 0

var attributes: AttributeBridge
var effects: StatusEffectBridge
var speed := -1
## Every signal as [kind, effect id, instance, stacks, tick, reason].
var log: Array = []


func before_test() -> void:
	log.clear()
	attributes = AttributeBridge.new()
	assert_str(attributes.configure([{"id": 0, "key": "speed", "default": 0.0, "min": 0.0, "max": 1000.0}])).is_empty()
	speed = attributes.get_attribute_id("speed")
	attributes.set_base_batch(PackedInt64Array([TARGET, OTHER]), speed, PackedFloat32Array([BASE, BASE]))
	effects = StatusEffectBridge.new()
	assert_str(effects.configure(attributes)).is_empty()
	effects.effect_started.connect(func(e: Dictionary) -> void: _record("started", e, ""))
	effects.effect_refreshed.connect(func(e: Dictionary) -> void: _record("refreshed", e, ""))
	effects.effect_periodic.connect(func(e: Dictionary) -> void: _record("periodic", e, ""))
	effects.effect_ended.connect(func(e: Dictionary, reason: String) -> void: _record("ended", e, reason))


func _record(kind: String, e: Dictionary, reason: String) -> void:
	log.append([kind, e["effect"], e["instance"], e["stacks"], effects.get_current_tick(), reason])


func _data(id: String, stacking: String, duration: int, extra := {}) -> StatusEffectData:
	var data := StatusEffectData.new()
	data.Id = id
	data.Stacking = stacking
	data.DurationTicks = duration
	data.Modifiers = [{"attribute": "speed", "op": OP_ADD, "value": 5.0}] as Array[Dictionary]
	for key: String in extra:
		data.set(key, extra[key])
	return data


func _register(data: StatusEffectData) -> void:
	assert_str(effects.register_effect(data)).is_empty()


func _speed(entity := TARGET) -> float:
	return attributes.evaluate_batch(PackedInt64Array([entity]), speed)[0]


func _kinds() -> Array:
	return log.map(func(entry: Array) -> String: return entry[0])


func test_independent_applications_are_separate_instances() -> void:
	_register(_data("haste", "independent", 10))
	var first: Dictionary = effects.apply("haste", TARGET, SOURCE)
	effects.tick(4)
	var second: Dictionary = effects.apply("haste", TARGET, SOURCE)
	assert_str(first["outcome"]).is_equal("Started")
	assert_str(second["outcome"]).is_equal("Started")
	assert_int(second["instance"]).is_not_equal(first["instance"])
	assert_float(_speed()).is_equal(BASE + 10.0)
	var listed: Array = effects.get_effects(TARGET)
	assert_array(listed.map(func(e: Dictionary) -> int: return e["expires_at_tick"])).is_equal([10, 14])
	effects.tick(10)
	assert_float(_speed()).is_equal(BASE + 5.0)
	effects.tick(14)
	assert_float(_speed()).is_equal(BASE)
	assert_array(_kinds()).is_equal(["started", "started", "ended", "ended"])


func test_refresh_duration_keeps_the_instance_and_moves_the_expiry() -> void:
	_register(_data("slow", "refresh_duration", 10))
	var first: Dictionary = effects.apply("slow", TARGET, SOURCE)
	effects.tick(5)
	var again: Dictionary = effects.apply("slow", TARGET, OTHER)
	assert_str(again["outcome"]).is_equal("Refreshed")
	assert_int(again["instance"]).is_equal(first["instance"])
	var effect: Dictionary = effects.get_effect(first["instance"])
	assert_int(effect["expires_at_tick"]).is_equal(15)
	assert_int(effect["remaining_ticks"]).is_equal(10)
	assert_int(effect["source"]).is_equal(SOURCE)
	assert_float(_speed()).is_equal(BASE + 5.0)
	effects.tick(14)
	assert_bool(effects.has_effect(TARGET, "slow")).is_true()
	effects.tick(15)
	assert_bool(effects.has_effect(TARGET, "slow")).is_false()
	assert_array(_kinds()).is_equal(["started", "refreshed", "ended"])


func test_replace_ends_the_old_instance_and_starts_one_with_the_new_source() -> void:
	_register(_data("mark", "replace", 0))
	var first: Dictionary = effects.apply("mark", TARGET, SOURCE)
	var second: Dictionary = effects.apply("mark", TARGET, OTHER)
	assert_str(second["outcome"]).is_equal("Replaced")
	assert_int(second["instance"]).is_not_equal(first["instance"])
	assert_array(log[1]).is_equal(["ended", "mark", first["instance"], 1, 0, "Replaced"])
	var listed: Array = effects.get_effects(TARGET)
	assert_int(listed.size()).is_equal(1)
	assert_int(listed[0]["source"]).is_equal(OTHER)
	assert_int(listed[0]["expires_at_tick"]).is_equal(-1)
	assert_float(_speed()).is_equal(BASE + 5.0)


func test_bounded_stack_counts_to_the_cap_and_each_stack_adds_its_modifiers() -> void:
	_register(_data("rage", "bounded_stack", 10, {"MaxStacks": 3}))
	for i in 4:
		effects.apply("rage", TARGET, SOURCE)
	var listed: Array = effects.get_effects(TARGET)
	assert_int(listed.size()).is_equal(1)
	assert_int(listed[0]["stacks"]).is_equal(3)
	assert_float(_speed()).is_equal(BASE + 15.0)
	assert_array(_kinds()).is_equal(["started", "refreshed", "refreshed", "refreshed"])
	effects.tick(10)
	assert_float(_speed()).is_equal(BASE)


func test_reject_refuses_a_second_application_and_says_why() -> void:
	_register(_data("shield", "reject", 10))
	var first: Dictionary = effects.apply("shield", TARGET, SOURCE)
	effects.tick(3)
	var second: Dictionary = effects.apply("shield", TARGET, SOURCE)
	assert_str(second["outcome"]).is_equal("RejectedStacking")
	assert_str(second["reason"]).contains("rejects")
	assert_int(second["instance"]).is_equal(first["instance"])
	assert_int(effects.get_effect(first["instance"])["expires_at_tick"]).is_equal(10)
	assert_float(_speed()).is_equal(BASE + 5.0)


func test_an_effect_expires_on_the_exact_tick() -> void:
	_register(_data("haste", "independent", 10))
	effects.tick(2)
	effects.apply("haste", TARGET, SOURCE)
	effects.tick(11)
	assert_float(_speed()).is_equal(BASE + 5.0)
	effects.tick(12)
	assert_float(_speed()).is_equal(BASE)
	assert_array(log[-1].slice(0, 2)).is_equal(["ended", "haste"])
	assert_int(log[-1][4]).is_equal(12)
	assert_str(log[-1][5]).is_equal("Expired")


func test_periodic_signals_fire_each_period_and_on_the_expiry_tick_before_it_ends() -> void:
	_register(_data("burn", "independent", 9, {"PeriodTicks": 3}))
	effects.apply("burn", TARGET, SOURCE)
	assert_int(effects.get_effects(TARGET)[0]["next_period_tick"]).is_equal(3)
	effects.tick(20)  # one call, every tick in between
	var ticks := log.filter(func(e: Array) -> bool: return e[0] == "periodic").map(func(e: Array) -> int: return e[4])
	assert_array(ticks).is_equal([3, 6, 9])
	assert_array(_kinds()).is_equal(["started", "periodic", "periodic", "periodic", "ended"])


func test_dispel_removes_only_dispellable_effects_with_a_matching_tag() -> void:
	_register(_data("curse", "independent", 0, {"Tags": PackedStringArray(["magic"]), "Dispellable": true}))
	_register(_data("venom", "independent", 0, {"Tags": PackedStringArray(["poison"]), "Dispellable": true}))
	_register(_data("blessing", "independent", 0, {"Tags": PackedStringArray(["magic"])}))
	for id: String in ["curse", "venom", "blessing"]:
		effects.apply(id, TARGET, SOURCE)
	assert_int(effects.dispel(TARGET, PackedStringArray(["magic"]))).is_equal(1)
	assert_array(effects.get_effects(TARGET).map(func(e: Dictionary) -> String: return e["effect"])).is_equal(["venom", "blessing"])
	assert_str(log[-1][5]).is_equal("Dispelled")
	assert_float(_speed()).is_equal(BASE + 10.0)
	assert_int(effects.dispel(TARGET, PackedStringArray(["unknown"]))).is_equal(0)


func test_destroyed_source_and_target_end_their_effects_and_refuse_new_ones() -> void:
	_register(_data("tether", "independent", 0, {"RemoveWhenSourceDestroyed": true}))
	_register(_data("scar", "independent", 0))
	effects.apply("tether", TARGET, SOURCE)
	effects.apply("scar", TARGET, SOURCE)
	effects.apply("scar", OTHER, SOURCE)
	assert_int(effects.entities_destroyed(PackedInt64Array([SOURCE]))).is_equal(1)
	assert_array(log[-1].slice(0, 2)).is_equal(["ended", "tether"])
	assert_str(log[-1][5]).is_equal("SourceDestroyed")
	assert_str(effects.apply("scar", OTHER, SOURCE)["outcome"]).is_equal("RejectedInvalidEntity")
	assert_float(_speed()).is_equal(BASE + 5.0)
	assert_int(effects.entities_destroyed(PackedInt64Array([TARGET]))).is_equal(1)
	assert_str(log[-1][5]).is_equal("TargetDestroyed")
	assert_float(_speed()).is_equal(BASE)
	var refused: Dictionary = effects.apply("scar", TARGET, EntityId.INVALID)
	assert_str(refused["outcome"]).is_equal("RejectedInvalidEntity")
	assert_str(refused["reason"]).contains("destroyed")
	assert_float(_speed(OTHER)).is_equal(BASE + 5.0)


func test_no_modifier_is_left_behind_by_any_ending() -> void:
	_register(_data("a", "independent", 5, {"Tags": PackedStringArray(["x"]), "Dispellable": true}))
	_register(_data("b", "replace", 0))
	var removed: Dictionary = effects.apply("a", TARGET, SOURCE)
	effects.apply("a", TARGET, SOURCE)
	effects.apply("a", TARGET, SOURCE)
	effects.apply("b", TARGET, SOURCE)
	effects.apply("b", TARGET, OTHER)
	assert_float(_speed()).is_equal(BASE + 20.0)
	assert_bool(effects.remove(removed["instance"])).is_true()
	assert_bool(effects.remove(removed["instance"])).is_false()
	assert_int(effects.dispel(TARGET, PackedStringArray(["x"]))).is_equal(2)
	effects.apply("a", TARGET, SOURCE)
	effects.tick(5)
	effects.entities_destroyed(PackedInt64Array([TARGET]))
	assert_int(effects.get_active_count()).is_equal(0)
	assert_float(_speed()).is_equal(BASE)
	var reasons := log.filter(func(e: Array) -> bool: return e[0] == "ended").map(func(e: Array) -> String: return e[5])
	assert_array(reasons).is_equal(["Replaced", "Removed", "Dispelled", "Dispelled", "Expired", "TargetDestroyed"])


func test_a_request_from_a_signal_handler_runs_after_the_state_is_committed() -> void:
	_register(_data("burn", "independent", 4))
	_register(_data("ash", "independent", 3))
	var seen := {}
	effects.effect_ended.connect(func(e: Dictionary, _reason: String) -> void:
		if e["effect"] == "burn":
			# The ended instance is gone and its modifier removed before the signal.
			seen["speed"] = _speed()
			seen["active"] = effects.get_active_count()
			seen["result"] = effects.apply("ash", e["target"], e["source"])
			seen["started_yet"] = effects.has_effect(TARGET, "ash"))
	effects.apply("burn", TARGET, SOURCE)
	effects.tick(10)
	assert_float(seen["speed"]).is_equal(BASE)
	assert_int(seen["active"]).is_equal(0)
	assert_str(seen["result"]["outcome"]).is_equal("Queued")
	assert_bool(seen["started_yet"]).is_false()
	# Queued at tick 4, it started at tick 4 and expired three ticks later.
	assert_array(log.map(func(e: Array) -> Array: return [e[0], e[1], e[4]])).is_equal([
		["started", "burn", 0], ["ended", "burn", 4], ["started", "ash", 4], ["ended", "ash", 7]])


func test_invalid_data_is_refused_with_a_readable_reason() -> void:
	assert_str(StatusEffectBridge.new().register_effect(_data("x", "independent", 1))).contains("configure")
	assert_str(effects.register_effect(null)).contains("no StatusEffectData")
	assert_str(effects.register_effect(_data("", "independent", 1))).contains("needs an id")
	assert_str(effects.register_effect(_data("x", "", 1))).contains("stacking must be one of independent")
	assert_str(effects.register_effect(_data("x", "bounded_stack", 1, {"MaxStacks": 0}))).contains("MaxStacks")
	assert_str(effects.register_effect(_data("x", "refresh_duration", 0))).contains("nothing to refresh")
	assert_str(effects.register_effect(_data("x", "independent", 2, {"PeriodTicks": 5}))).contains("never fires")
	var bad_attribute := _data("x", "independent", 1)
	bad_attribute.Modifiers = [{"attribute": "armor", "op": OP_ADD, "value": 1.0}] as Array[Dictionary]
	assert_str(effects.register_effect(bad_attribute)).is_equal("effect 'x': modifier 0: unknown attribute 'armor'")
	var bad_op := _data("x", "independent", 1)
	bad_op.Modifiers = [{"attribute": "speed", "op": 7, "value": 1.0}] as Array[Dictionary]
	assert_str(effects.register_effect(bad_op)).contains("'op' must be")
	var bad_value := _data("x", "independent", 1)
	bad_value.Modifiers = [{"attribute": "speed", "op": OP_ADD, "value": INF}] as Array[Dictionary]
	assert_str(effects.register_effect(bad_value)).contains("finite")
	assert_bool(effects.has_definition("x")).is_false()
	_register(_data("x", "independent", 1))
	assert_str(effects.register_effect(_data("x", "independent", 1))).contains("already registered")
	var unknown: Dictionary = effects.apply("nope", TARGET, SOURCE)
	assert_str(unknown["outcome"]).is_equal("UnknownDefinition")
	assert_str(unknown["reason"]).contains("'nope'")
