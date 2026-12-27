extends GdUnitTestSuite
## #453: suppression from incoming fire. SuppressionBridge rises with shots and near misses, holds through the
## recovery delay, recovers, filters own-team fire, scales by resistance and the game's hit multiplier, crosses named
## thresholds with hysteresis, and holds a status effect while an entity is in a threshold (removed on recovery and
## on death). Weapons (AttackComponent, ProjectileData) report only when they have a suppression amount. #467: the
## effect survives a queued exit and re-entry, and a reconfigured StatusEffectBridge keeps its new effects.

const BLUE := 0
const RED := 1
const SHOOTER := 1 | (1 << 32)
const TARGET := 2 | (1 << 32)
const NEIGHBOUR := 3 | (1 << 32)
const FRIEND := 4 | (1 << 32)
const TICK := 0.1

var field: SuppressionBridge
## Every threshold signal as [kind, entity, threshold name].
var signals: Array = []
var cover_calls: Array = []


func before_test() -> void:
	signals.clear()
	cover_calls.clear()
	field = SuppressionBridge.new()
	field.recovery_delay = 1.0
	field.recovery_rate = 0.5
	field.threshold_entered.connect(func(entity: int, threshold: StringName) -> void: signals.append(["entered", entity, threshold]))
	field.threshold_exited.connect(func(entity: int, threshold: StringName) -> void: signals.append(["exited", entity, threshold]))
	assert_bool(field.track(TARGET, RED, 1.0)).is_true()
	assert_bool(field.track(NEIGHBOUR, RED, 1.0)).is_true()
	assert_bool(field.track(FRIEND, BLUE, 1.0)).is_true()
	field.set_positions(PackedInt64Array([TARGET, NEIGHBOUR, FRIEND]),
		PackedVector3Array([Vector3(10, 0, 0), Vector3(12, 0, 0), Vector3(10, 0, 1)]))


func _shoot(amount := 0.2, radius := 0.0) -> int:
	return field.report_shot(SHOOTER, BLUE, TARGET, Vector3(10, 0, 0), amount, radius)


func _steps(count: int) -> void:
	for i in count:
		field.step(TICK)


func test_a_shot_raises_its_target_and_the_value_is_capped_at_one() -> void:
	assert_int(_shoot(0.3)).is_equal(1)
	assert_float(field.get_suppression(TARGET)).is_equal_approx(0.3, 0.0001)
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal(0.0)
	for i in 5:
		_shoot(0.3)
	assert_float(field.get_suppression(TARGET)).is_equal(1.0)


func test_the_value_holds_through_the_delay_then_recovers_to_zero() -> void:
	_shoot(0.8)
	_steps(10)  # exactly the 1 s delay
	assert_float(field.get_suppression(TARGET)).is_equal_approx(0.8, 0.0001)
	_steps(2)  # 0.2 s past it at 0.5 per second
	assert_float(field.get_suppression(TARGET)).is_equal_approx(0.7, 0.0001)
	_steps(20)
	assert_float(field.get_suppression(TARGET)).is_equal(0.0)


func test_new_fire_restarts_the_delay() -> void:
	_shoot(0.5)
	_steps(15)
	var recovering := field.get_suppression(TARGET)
	assert_float(recovering).is_less(0.5)
	_shoot(0.1)
	_steps(10)
	assert_float(field.get_suppression(TARGET)).is_equal_approx(recovering + 0.1, 0.0001)


func test_a_near_miss_reaches_the_edge_of_the_radius_and_no_farther() -> void:
	# NEIGHBOUR is exactly 2 from the impact; the edge is inside.
	assert_int(field.report_impact(SHOOTER, BLUE, Vector3(10, 0, 0), 0.25, 2.0)).is_equal(2)
	assert_float(field.get_suppression(TARGET)).is_equal_approx(0.25, 0.0001)
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal_approx(0.25, 0.0001)
	field.set_positions(PackedInt64Array([NEIGHBOUR]), PackedVector3Array([Vector3(12.01, 0, 0)]))
	field.report_impact(SHOOTER, BLUE, Vector3(10, 0, 0), 0.25, 2.0)
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal_approx(0.25, 0.0001)
	# Height counts: an aircraft 3 above the impact is outside a radius of 2.
	field.set_positions(PackedInt64Array([NEIGHBOUR]), PackedVector3Array([Vector3(10, 3, 0)]))
	field.report_impact(SHOOTER, BLUE, Vector3(10, 0, 0), 0.25, 2.0)
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal_approx(0.25, 0.0001)


func test_own_team_fire_is_ignored_unless_friendly_fire_is_on() -> void:
	# FRIEND (blue) stands 1 from the impact of a blue shot.
	_shoot(0.4, 2.0)
	assert_float(field.get_suppression(FRIEND)).is_equal(0.0)
	field.friendly_fire = true
	_shoot(0.4, 2.0)
	assert_float(field.get_suppression(FRIEND)).is_equal_approx(0.4, 0.0001)
	# The shooter never suppresses itself.
	field.track(SHOOTER, BLUE, 1.0)
	field.set_positions(PackedInt64Array([SHOOTER]), PackedVector3Array([Vector3(10, 0, 0)]))
	_shoot(0.4, 2.0)
	assert_float(field.get_suppression(SHOOTER)).is_equal(0.0)


func test_resistance_scales_every_hit_and_zero_is_immune() -> void:
	field.set_resistance(TARGET, 0.0)
	field.set_resistance(NEIGHBOUR, 0.5)
	assert_int(_shoot(0.4, 2.0)).is_equal(1)
	assert_float(field.get_suppression(TARGET)).is_equal(0.0)
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal_approx(0.2, 0.0001)
	assert_bool(field.track(5 | (1 << 32), RED, -1.0)).is_false()


func test_the_hit_multiplier_scales_each_entity_and_zero_leaves_it_untouched() -> void:
	assert_bool(field.set_hit_multiplier(_cover)).is_true()
	_shoot(0.4, 2.0)
	assert_float(field.get_suppression(TARGET)).is_equal_approx(0.2, 0.0001)
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal(0.0)
	assert_array(cover_calls).is_equal([[TARGET, SHOOTER, Vector3(10, 0, 0)], [NEIGHBOUR, SHOOTER, Vector3(10, 0, 0)]])
	field.clear_hit_multiplier()
	_shoot(0.4, 2.0)
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal_approx(0.4, 0.0001)


func test_a_lambda_hit_multiplier_is_refused() -> void:
	assert_bool(field.set_hit_multiplier(func(_e: int, _s: int, _i: Vector3) -> float: return 0.0)).is_false()
	_shoot(0.4)
	assert_float(field.get_suppression(TARGET)).is_equal_approx(0.4, 0.0001)


# The demo-style cover rule: NEIGHBOUR is behind a wall, the rest half covered.
func _cover(entity: int, source: int, impact: Vector3) -> float:
	cover_calls.append([entity, source, impact])
	return 0.0 if entity == NEIGHBOUR else 0.5


func _pass_damage(_target: int, amount: int, _source: int, _damage_type: StringName) -> int:
	return amount


func test_thresholds_have_hysteresis() -> void:
	assert_bool(field.add_threshold(&"suppressed", 0.5, 0.3, "")).is_true()
	assert_bool(field.add_threshold(&"pinned", 0.9, 0.6, "")).is_true()
	_shoot(0.5)
	assert_array(signals).is_equal([["entered", TARGET, &"suppressed"]])
	assert_bool(field.is_in(TARGET, &"suppressed")).is_true()
	# Falling below enter but above exit keeps it.
	_steps(10 + 3)  # 0.5 - 0.15 = 0.35
	assert_bool(field.is_in(TARGET, &"suppressed")).is_true()
	_shoot(0.1)  # 0.45: below enter, no second signal
	assert_int(signals.size()).is_equal(1)
	_shoot(0.5)  # 0.95: both
	assert_array(field.get_thresholds(TARGET)).is_equal([&"suppressed", &"pinned"])
	_steps(10 + 8)  # 0.95 - 0.4 = 0.55: below pinned's exit, above suppressed's
	assert_array(field.get_thresholds(TARGET)).is_equal([&"suppressed"])
	_steps(6)  # 0.25: below suppressed's exit
	assert_array(field.get_thresholds(TARGET)).is_empty()
	assert_array(signals).is_equal([["entered", TARGET, &"suppressed"], ["entered", TARGET, &"pinned"],
		["exited", TARGET, &"pinned"], ["exited", TARGET, &"suppressed"]])


func test_bad_thresholds_are_refused() -> void:
	assert_bool(field.add_threshold(&"pinned", 0.5, 0.3, "")).is_true()
	assert_bool(field.add_threshold(&"pinned", 0.8, 0.3, "")).is_false()
	assert_bool(field.add_threshold(&"open", 0.5, 0.5, "")).is_false()
	assert_bool(field.add_threshold(&"zero", 0.0, 0.0, "")).is_false()
	assert_bool(field.add_threshold(&"over", 1.5, 0.1, "")).is_false()
	assert_array(field.get_threshold_names()).is_equal([&"pinned"])


func test_a_threshold_effect_is_held_and_removed_on_recovery_and_on_death() -> void:
	var attributes := AttributeBridge.new()
	assert_str(attributes.configure([{"id": 0, "key": "speed", "default": 0.0, "min": 0.0, "max": 100.0}])).is_empty()
	var speed := attributes.get_attribute_id("speed")
	attributes.set_base_batch(PackedInt64Array([TARGET, NEIGHBOUR]), speed, PackedFloat32Array([10.0, 10.0]))
	var effects := StatusEffectBridge.new()
	assert_str(effects.configure(attributes)).is_empty()
	var slow := StatusEffectData.new()
	slow.Id = "pinned_slow"
	slow.Stacking = "reject"
	slow.Modifiers = [{"attribute": "speed", "op": 1, "value": 0.0}] as Array[Dictionary]
	assert_str(effects.register_effect(slow)).is_empty()
	field.set_status_effects(effects)
	field.add_threshold(&"pinned", 0.5, 0.2, "pinned_slow")
	field.report_impact(SHOOTER, BLUE, Vector3(11, 0, 0), 0.6, 1.0)  # both RED units
	assert_bool(effects.has_effect(TARGET, "pinned_slow")).is_true()
	assert_bool(effects.has_effect(NEIGHBOUR, "pinned_slow")).is_true()
	assert_float(attributes.evaluate_batch(PackedInt64Array([TARGET]), speed)[0]).is_equal(0.0)
	# Recovery: 0.6 falls below 0.2 within 0.9 s after the delay.
	_steps(10 + 9)
	assert_bool(field.is_in(TARGET, &"pinned")).is_false()
	assert_bool(effects.has_effect(TARGET, "pinned_slow")).is_false()
	assert_float(attributes.evaluate_batch(PackedInt64Array([TARGET]), speed)[0]).is_equal(10.0)
	# Death: the neighbour, pinned again, dies while pinned.
	field.report_impact(SHOOTER, BLUE, Vector3(12, 0, 0), 0.6, 0.5)
	assert_bool(effects.has_effect(NEIGHBOUR, "pinned_slow")).is_true()
	assert_int(field.entities_destroyed(PackedInt64Array([NEIGHBOUR, SHOOTER]))).is_equal(1)
	assert_bool(effects.has_effect(NEIGHBOUR, "pinned_slow")).is_false()
	assert_bool(field.is_tracked(NEIGHBOUR)).is_false()
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal(0.0)
	assert_array(signals).is_equal([["entered", TARGET, &"pinned"], ["entered", NEIGHBOUR, &"pinned"],
		["exited", TARGET, &"pinned"], ["exited", NEIGHBOUR, &"pinned"],
		["entered", NEIGHBOUR, &"pinned"], ["exited", NEIGHBOUR, &"pinned"]])


func test_a_handler_sees_the_effect_already_applied_and_its_own_reports_follow() -> void:
	var effects := _speed_effects()
	field.set_status_effects(effects)
	field.add_threshold(&"pinned", 0.5, 0.2, "pinned_slow")
	var seen: Array = []
	field.threshold_entered.connect(func(entity: int, _name: StringName) -> void:
		seen.append(effects.has_effect(entity, "pinned_slow"))
		if entity == TARGET:
			field.report_shot(SHOOTER, BLUE, NEIGHBOUR, Vector3(12, 0, 0), 0.6, 0.0))
	_shoot(0.6)
	assert_array(seen).is_equal([true, true])
	assert_array(signals).is_equal([["entered", TARGET, &"pinned"], ["entered", NEIGHBOUR, &"pinned"]])


# Review of #463: a cover rule that untracks the entity it is asked about (it died behind its wall).
func _untrack_target(entity: int, _source: int, _impact: Vector3) -> float:
	cover_calls.append(entity)
	if entity == TARGET:
		field.untrack(TARGET)
	return 1.0


func test_a_hit_multiplier_that_untracks_an_entity_leaves_it_out_and_goes_on() -> void:
	var effects := _speed_effects()
	field.set_status_effects(effects)
	field.add_threshold(&"pinned", 0.5, 0.2, "pinned_slow")
	field.set_hit_multiplier(_untrack_target)
	assert_int(field.report_impact(SHOOTER, BLUE, Vector3(11, 0, 0), 0.6, 1.0)).is_equal(1)
	assert_array(cover_calls).is_equal([TARGET, NEIGHBOUR])
	assert_bool(field.is_tracked(TARGET)).is_false()
	assert_bool(effects.has_effect(TARGET, "pinned_slow")).is_false()
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal_approx(0.6, 0.0001)
	assert_bool(effects.has_effect(NEIGHBOUR, "pinned_slow")).is_true()
	assert_array(signals).is_equal([["entered", NEIGHBOUR, &"pinned"]])


func test_an_effect_the_game_applied_is_not_removed_by_recovery() -> void:
	var effects := _speed_effects()
	field.set_status_effects(effects)
	field.add_threshold(&"pinned", 0.5, 0.2, "pinned_slow")
	var own: int = effects.apply("pinned_slow", TARGET, EntityId.INVALID)["instance"]
	_shoot(0.6)  # stacking reject: suppression gets the game's instance back and does not hold it
	assert_bool(field.is_in(TARGET, &"pinned")).is_true()
	_steps(10 + 9)
	assert_bool(field.is_in(TARGET, &"pinned")).is_false()
	assert_bool(effects.has_effect(TARGET, "pinned_slow")).is_true()
	assert_bool(effects.remove(own)).is_true()


func test_two_thresholds_cannot_hold_the_same_effect() -> void:
	assert_bool(field.add_threshold(&"low", 0.3, 0.1, "pinned_slow")).is_true()
	assert_bool(field.add_threshold(&"high", 0.8, 0.5, "pinned_slow")).is_false()
	assert_bool(field.add_threshold(&"plain", 0.6, 0.4, "")).is_true()
	assert_bool(field.add_threshold(&"plain_too", 0.7, 0.4, "")).is_true()
	assert_array(field.get_threshold_names()).is_equal([&"low", &"plain", &"plain_too"])


func test_batched_deaths_exit_in_entity_id_order() -> void:
	field.add_threshold(&"pinned", 0.5, 0.2, "")
	field.report_impact(SHOOTER, BLUE, Vector3(11, 0, 0), 0.6, 1.0)
	signals.clear()
	assert_int(field.entities_destroyed(PackedInt64Array([NEIGHBOUR, TARGET, NEIGHBOUR]))).is_equal(2)
	assert_array(signals).is_equal([["exited", TARGET, &"pinned"], ["exited", NEIGHBOUR, &"pinned"]])


func test_an_effect_is_removed_through_the_bridge_that_applied_it() -> void:
	var first := _speed_effects()
	var second := _speed_effects()
	field.set_status_effects(first)
	field.add_threshold(&"pinned", 0.5, 0.2, "pinned_slow")
	_shoot(0.6)
	assert_bool(first.has_effect(TARGET, "pinned_slow")).is_true()
	field.set_status_effects(second)
	field.untrack(TARGET)
	assert_bool(first.has_effect(TARGET, "pinned_slow")).is_false()
	assert_bool(second.has_effect(TARGET, "pinned_slow")).is_false()


var _queued_effects: StatusEffectBridge
var _untrack_in_handler := false


# A status effect handler of the game's own (an effect on FRIEND started) that reports fire: the threshold effect it
# causes is queued by the status effect bridge, which is dispatching.
func _shoot_neighbour_on_start(effect: Dictionary) -> void:
	if effect["target"] == FRIEND:
		field.report_shot(SHOOTER, BLUE, NEIGHBOUR, Vector3(12, 0, 0), 0.6, 0.0)
		if _untrack_in_handler:
			field.untrack(NEIGHBOUR)


func test_an_effect_queued_from_a_status_effect_handler_is_held_and_removed() -> void:
	_queued_effects = _speed_effects()
	field.set_status_effects(_queued_effects)
	field.add_threshold(&"pinned", 0.5, 0.2, "pinned_slow")
	_queued_effects.effect_started.connect(_shoot_neighbour_on_start)
	_queued_effects.apply("pinned_slow", FRIEND, EntityId.INVALID)
	assert_bool(field.is_in(NEIGHBOUR, &"pinned")).is_true()
	assert_bool(_queued_effects.has_effect(NEIGHBOUR, "pinned_slow")).is_true()
	_steps(10 + 9)
	assert_bool(field.is_in(NEIGHBOUR, &"pinned")).is_false()
	assert_bool(_queued_effects.has_effect(NEIGHBOUR, "pinned_slow")).is_false()


func test_a_queued_effect_is_removed_when_the_entity_left_the_threshold_before_it_ran() -> void:
	_queued_effects = _speed_effects()
	field.set_status_effects(_queued_effects)
	field.add_threshold(&"pinned", 0.5, 0.2, "pinned_slow")
	_untrack_in_handler = true
	_queued_effects.effect_started.connect(_shoot_neighbour_on_start)
	_queued_effects.apply("pinned_slow", FRIEND, EntityId.INVALID)
	_untrack_in_handler = false
	assert_bool(field.is_tracked(NEIGHBOUR)).is_false()
	assert_bool(_queued_effects.has_effect(NEIGHBOUR, "pinned_slow")).is_false()
	assert_array(signals).is_equal([["entered", NEIGHBOUR, &"pinned"], ["exited", NEIGHBOUR, &"pinned"]])


var _reenter_in_handler := false


# #467: a status effect handler that pins NEIGHBOUR, lets it recover and pins it again, all before the queued
# applications run.
func _pin_recover_pin_on_start(effect: Dictionary) -> void:
	if effect["target"] != FRIEND:
		return
	field.report_shot(SHOOTER, BLUE, NEIGHBOUR, Vector3(12, 0, 0), 0.6, 0.0)
	_steps(10 + 9)  # 0.6 falls below 0.2
	field.report_shot(SHOOTER, BLUE, NEIGHBOUR, Vector3(12, 0, 0), 0.6, 0.0)


func test_a_queued_exit_and_entry_keeps_the_effect_while_the_entity_is_in_the_threshold() -> void:
	for stacking in ["reject", "independent", "replace"]:
		before_test()
		_queued_effects = _speed_effects(stacking)
		field.set_status_effects(_queued_effects)
		field.add_threshold(&"pinned", 0.5, 0.2, "pinned_slow")
		_queued_effects.effect_started.connect(_pin_recover_pin_on_start)
		_queued_effects.apply("pinned_slow", FRIEND, EntityId.INVALID)
		assert_array(signals).is_equal([["entered", NEIGHBOUR, &"pinned"], ["exited", NEIGHBOUR, &"pinned"],
			["entered", NEIGHBOUR, &"pinned"]])
		assert_bool(field.is_in(NEIGHBOUR, &"pinned")).override_failure_message(stacking).is_true()
		assert_int(_queued_effects.get_effects(NEIGHBOUR).size()).override_failure_message(stacking).is_equal(1)
		# The record that holds it now removes it on recovery (from about 0.75).
		_steps(10 + 12)
		assert_bool(field.is_in(NEIGHBOUR, &"pinned")).is_false()
		assert_bool(_queued_effects.has_effect(NEIGHBOUR, "pinned_slow")).override_failure_message(stacking).is_false()
		assert_bool(_queued_effects.has_effect(FRIEND, "pinned_slow")).is_true()


func test_a_reconfigured_bridge_keeps_the_effects_of_its_new_configuration() -> void:
	var attributes := AttributeBridge.new()
	attributes.configure([{"id": 0, "key": "speed", "default": 0.0, "min": 0.0, "max": 100.0}])
	var effects := StatusEffectBridge.new()
	effects.configure(attributes)
	var slow := StatusEffectData.new()
	slow.Id = "pinned_slow"
	slow.Stacking = "reject"
	effects.register_effect(slow)
	field.set_status_effects(effects)
	field.add_threshold(&"pinned", 0.5, 0.2, "pinned_slow")
	_shoot(0.6)
	var held: int = effects.get_effects(TARGET)[0]["instance"]
	# Configured again: the held effect ends, and the new configuration starts its instance IDs over.
	assert_str(effects.configure(attributes)).is_empty()
	assert_str(effects.register_effect(slow)).is_empty()
	assert_bool(effects.has_effect(TARGET, "pinned_slow")).is_false()
	var own: int = effects.apply("pinned_slow", NEIGHBOUR, EntityId.INVALID)["instance"]
	assert_int(own).is_equal(held)
	_steps(10 + 9)  # TARGET recovers and leaves the threshold
	assert_bool(field.is_in(TARGET, &"pinned")).is_false()
	assert_bool(effects.has_effect(NEIGHBOUR, "pinned_slow")).is_true()
	assert_bool(effects.remove(own)).is_true()


# A game handler that reports fire when the bridge's configure() ends the old effects.
func _shoot_neighbour_on_end(effect: Dictionary, _reason: String) -> void:
	if effect["target"] == FRIEND:
		field.report_shot(SHOOTER, BLUE, NEIGHBOUR, Vector3(12, 0, 0), 0.6, 0.0)


func test_fire_reported_while_the_bridge_is_configured_again_leaves_no_modifier() -> void:
	var attributes := AttributeBridge.new()
	attributes.configure([{"id": 0, "key": "speed", "default": 0.0, "min": 0.0, "max": 100.0}])
	var speed := attributes.get_attribute_id("speed")
	attributes.set_base_batch(PackedInt64Array([NEIGHBOUR]), speed, PackedFloat32Array([10.0]))
	var effects := StatusEffectBridge.new()
	effects.configure(attributes)
	var slow := StatusEffectData.new()
	slow.Id = "pinned_slow"
	slow.Stacking = "reject"
	slow.Modifiers = [{"attribute": "speed", "op": 1, "value": 0.0}] as Array[Dictionary]
	effects.register_effect(slow)
	field.set_status_effects(effects)
	field.add_threshold(&"pinned", 0.5, 0.2, "pinned_slow")
	effects.apply("pinned_slow", FRIEND, EntityId.INVALID)
	effects.effect_ended.connect(_shoot_neighbour_on_end)
	assert_str(effects.configure(attributes)).is_empty()
	assert_bool(field.is_in(NEIGHBOUR, &"pinned")).is_true()
	assert_int(effects.get_active_count()).is_equal(0)
	assert_float(attributes.evaluate_batch(PackedInt64Array([NEIGHBOUR]), speed)[0]).is_equal(10.0)


func test_the_same_fire_gives_the_same_result() -> void:
	var runs: Array = []
	for run in 2:
		before_test()
		field.add_threshold(&"suppressed", 0.3, 0.1, "")
		for i in 20:
			field.report_impact(SHOOTER, BLUE, Vector3(10 + (i % 3), 0, 0), 0.07, 1.5)
			field.step(TICK)
		runs.append([field.get_suppression(TARGET), field.get_suppression(NEIGHBOUR), signals.duplicate()])
	assert_array(runs[0]).is_equal(runs[1])


func test_an_untracked_entity_reads_zero_and_is_never_suppressed() -> void:
	var stranger := 9 | (1 << 32)
	field.set_positions(PackedInt64Array([stranger]), PackedVector3Array([Vector3(10, 0, 0)]))
	assert_int(field.report_shot(SHOOTER, BLUE, stranger, Vector3(10, 0, 0), 0.5, 0.0)).is_equal(0)
	assert_float(field.get_suppression(stranger)).is_equal(0.0)
	assert_array(field.get_thresholds(stranger)).is_empty()
	assert_int(field.tracked_count).is_equal(3)


func test_fire_without_an_amount_changes_nothing() -> void:
	field.add_threshold(&"suppressed", 0.1, 0.0, "")
	assert_int(_shoot(0.0, 5.0)).is_equal(0)
	assert_float(field.get_suppression(TARGET)).is_equal(0.0)
	assert_array(signals).is_empty()


# --- Weapons -------------------------------------------------------------------------------------------------------

func test_an_attack_with_suppression_reports_a_shot_and_without_it_reports_nothing() -> void:
	var registry := EntityRegistry.new()
	add_child(registry)
	var attacker := _unit(BLUE, Vector3.ZERO)
	var weapon := MeleeAttackComponent.new()
	weapon.attack_range = 20.0
	weapon.damage = 1
	weapon.cooldown = 0.0
	_add(attacker, weapon)
	var victim := _unit(RED, Vector3(10, 0, 0))
	_add(victim, _health())
	var bystander := _unit(RED, Vector3(11, 0, 0))
	add_child(attacker)
	add_child(victim)
	add_child(bystander)
	weapon.suppression_field = field
	field.track(victim.entity_id, RED, 1.0)
	field.track(bystander.entity_id, RED, 1.0)
	field.set_positions(PackedInt64Array([victim.entity_id, bystander.entity_id]),
		PackedVector3Array([victim.global_position, bystander.global_position]))
	assert_int(weapon.attack(victim)).is_equal(1)
	assert_float(field.get_suppression(victim.entity_id)).is_equal(0.0)
	weapon.suppression = 0.3
	weapon.suppression_radius = 1.5
	assert_int(weapon.attack(victim)).is_equal(1)
	assert_float(field.get_suppression(victim.entity_id)).is_equal_approx(0.3, 0.0001)
	assert_float(field.get_suppression(bystander.entity_id)).is_equal_approx(0.3, 0.0001)
	attacker.free()
	victim.free()
	bystander.free()
	registry.free()


func test_projectiles_suppress_on_a_hit_and_on_a_near_miss_and_unconfigured_ones_do_not() -> void:
	var events := []
	for configured in [false, true]:
		before_test()
		var simulation := ProjectileSimulationBridge.new()
		simulation.set_damage_sink(_pass_damage)
		simulation.set_suppression(field)
		simulation.set_targets(PackedInt64Array([TARGET]), PackedVector3Array([Vector3(10, 0, 0)]), PackedInt32Array())
		var data := ProjectileData.new()
		data.motion = ProjectileData.Motion.INSTANT
		data.damage = 5
		if configured:
			data.suppression = 0.4
			data.suppression_radius = 2.0
		data.spawn(simulation, SHOOTER, TARGET, Vector3.ZERO, BLUE)
		simulation.step(TICK)
		events.append(simulation.drain_events())
		if configured:
			assert_float(field.get_suppression(TARGET)).is_equal_approx(0.4, 0.0001)
			assert_float(field.get_suppression(NEIGHBOUR)).is_equal_approx(0.4, 0.0001)
			assert_float(field.get_suppression(FRIEND)).is_equal(0.0)
		else:
			assert_float(field.get_suppression(TARGET)).is_equal(0.0)
			assert_float(field.get_suppression(NEIGHBOUR)).is_equal(0.0)
	# Suppression changes nothing about the hit itself.
	assert_array(events[1]).is_equal(events[0])


func test_a_projectile_that_loses_its_target_still_suppresses_where_it_stopped() -> void:
	var simulation := ProjectileSimulationBridge.new()
	simulation.set_suppression(field)
	simulation.set_targets(PackedInt64Array([TARGET]), PackedVector3Array([Vector3(10, 0, 0)]), PackedInt32Array())
	var data := ProjectileData.new()
	data.motion = ProjectileData.Motion.TRAVELLING
	data.speed = 100.0
	data.suppression = 0.3
	data.suppression_radius = 1.0
	data.spawn(simulation, SHOOTER, TARGET, Vector3(11.5, 0, 0), BLUE)
	simulation.set_targets(PackedInt64Array(), PackedVector3Array(), PackedInt32Array())  # the target is gone
	simulation.step(TICK)
	assert_str(simulation.drain_events()[0]["outcome"]).is_equal("target_lost")
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal_approx(0.3, 0.0001)
	assert_float(field.get_suppression(TARGET)).is_equal(0.0)


func test_a_blast_suppresses_within_its_blast_radius() -> void:
	var simulation := ProjectileSimulationBridge.new()
	var area := AreaDamageBridge.new()
	simulation.set_area_damage(area)
	simulation.set_suppression(field)
	simulation.set_targets(PackedInt64Array([TARGET]), PackedVector3Array([Vector3(10, 0, 0)]), PackedInt32Array())
	var data := ProjectileData.new()
	data.motion = ProjectileData.Motion.INSTANT
	data.blast_radius = 2.0
	data.suppression = 0.5
	data.spawn(simulation, SHOOTER, TARGET, Vector3.ZERO, BLUE)
	simulation.step(TICK)
	assert_float(field.get_suppression(NEIGHBOUR)).is_equal_approx(0.5, 0.0001)


func _speed_effects(stacking := "reject") -> StatusEffectBridge:
	var attributes := AttributeBridge.new()
	attributes.configure([{"id": 0, "key": "speed", "default": 0.0, "min": 0.0, "max": 100.0}])
	var effects := StatusEffectBridge.new()
	effects.configure(attributes)
	var slow := StatusEffectData.new()
	slow.Id = "pinned_slow"
	slow.Stacking = stacking
	effects.register_effect(slow)
	return effects


func _unit(team: int, pos: Vector3) -> UnitEntity:
	var unit := UnitEntity.new()
	unit.team = team
	var components := Node.new()
	components.name = "Components"
	unit.add_child(components)
	unit.position = pos
	return unit


func _add(unit: UnitEntity, component: Node) -> void:
	unit.get_node("Components").add_child(component)
	component.owner = unit


func _health() -> DamageableComponent:
	var health := DamageableComponent.new()
	health.max_health = 100
	return health
