extends GdUnitTestSuite
## #455: the downed state on the Node path. A DownedComponent next to the DamageableComponent: down instead of
## destroyed, bleed out, finished off, rescued, a rescuer killed, downed or ordered away, two rescuers, an
## interrupted rescue that continues or restarts, ENTITY_DESTROYED exactly once with the kill for who put it down,
## no orders, attacks or acquisition while down, vision, population and match rules for a unit that does not count,
## containment, and an entity without the option that behaves as before.

const TICK := 1.0 / 30.0

var registry: EntityRegistry
var channel: EventChannel
var events: Array[GameEvent] = []
var nodes: Array[Node] = []


func before_test() -> void:
	registry = auto_free(EntityRegistry.new())
	add_child(registry)
	channel = EventChannel.new()
	channel.domain = &"combat"
	channel.subscribe(func(e: GameEvent) -> void: events.append(e))


func after_test() -> void:
	for node in nodes:
		if is_instance_valid(node):
			node.free()
	nodes.clear()
	events.clear()


## A 3D unit with 40 health at (x, 0, z) and, when `downable`, a DownedComponent ticked by hand: 10 ticks to bleed
## out, finished above 5 damage, 4 ticks of rescue work, back with a quarter of its health, rescue range 2.
func _unit(team: int, x: float, downable := true, restart := false) -> UnitEntity:
	var unit := UnitEntity.new()
	unit.team = team
	unit.position = Vector3(x, 0, 0)
	var components := Node.new()
	components.name = "Components"
	unit.add_child(components)
	var health := DamageableComponent.new()
	health.max_health = 40
	health.is_repairable = true
	health.event_channel = channel
	components.add_child(health)
	health.owner = unit
	if downable:
		var downed := DownedComponent.new()
		downed.bleed_out_ticks = 10
		downed.finish_damage = 5
		downed.rescue_ticks = 4
		downed.rescue_health_share = 0.25
		downed.rescue_range = 2.0
		downed.restart_interrupted_rescue = restart
		downed.auto_step = false
		components.add_child(downed)
		downed.owner = unit
	add_child(unit)
	nodes.append(unit)
	return unit


func _health(unit: Node) -> DamageableComponent:
	return BaseComponent.find_on(unit, DamageableComponent) as DamageableComponent


func _downed(unit: Node) -> DownedComponent:
	return BaseComponent.find_on(unit, DownedComponent) as DownedComponent


func _tick(unit: Node, times := 1) -> void:
	for i in times:
		_downed(unit).tick()


func _named(event_name: StringName) -> Array[GameEvent]:
	return events.filter(func(e: GameEvent) -> bool: return e.name == event_name)


func _put_down(unit: Node, attacker: Node) -> void:
	_health(unit).apply_damage(60, attacker.entity_id, &"kinetic", DamageableComponent.DamageSource.PROJECTILE)
	assert_bool(_downed(unit).is_downed()).is_true()


func test_zero_health_puts_the_unit_down_instead_of_destroying_it() -> void:
	var soldier := _unit(0, 0)
	var enemy := _unit(1, 10, false)
	var downs: Array = []
	_downed(soldier).downed.connect(func(source: int) -> void: downs.append(source))
	var applied := _health(soldier).apply_damage(60, enemy.entity_id, &"kinetic", DamageableComponent.DamageSource.PROJECTILE)
	assert_int(applied).is_equal(40)
	assert_bool(_health(soldier).is_alive()).is_true()
	assert_bool(_health(soldier).is_downed()).is_true()
	assert_int(_health(soldier).current_health).is_equal(0)
	assert_array(downs).is_equal([enemy.entity_id])
	assert_int(_downed(soldier).get_downed_by()).is_equal(enemy.entity_id)
	assert_int(_downed(soldier).get_ticks_left()).is_equal(10)
	assert_array(_named(GameEvents.ENTITY_DESTROYED)).is_empty()
	var down_events := _named(GameEvents.ENTITY_DOWNED)
	assert_int(down_events.size()).is_equal(1)
	assert_int(down_events[0].subject).is_equal(soldier.entity_id)
	assert_int(down_events[0].other).is_equal(enemy.entity_id)
	assert_str(down_events[0].payload["damage_type"]).is_equal("kinetic")
	assert_int(_health(soldier).repair(10)).is_equal(0)


func test_a_downed_unit_bleeds_out_once_with_the_kill_for_who_put_it_down() -> void:
	var soldier := _unit(0, 0)
	var enemy := _unit(1, 10, false)
	var lost: Array = []
	var destroyed := [0]
	_downed(soldier).lost.connect(func(killer: int, cause: StringName) -> void: lost.append([killer, cause]))
	_health(soldier).on_destroyed.connect(func() -> void: destroyed[0] += 1)
	_put_down(soldier, enemy)
	_tick(soldier, 9)
	assert_int(_downed(soldier).get_ticks_left()).is_equal(1)
	assert_array(_named(GameEvents.ENTITY_DESTROYED)).is_empty()
	_tick(soldier, 5)
	assert_bool(_health(soldier).is_alive()).is_false()
	assert_bool(_downed(soldier).is_downed()).is_false()
	var deaths := _named(GameEvents.ENTITY_DESTROYED)
	assert_int(deaths.size()).is_equal(1)
	assert_int(deaths[0].other).is_equal(enemy.entity_id)
	assert_str(deaths[0].payload["cause"]).is_equal("bled_out")
	assert_bool(deaths[0].payload["downed"]).is_true()
	assert_str(deaths[0].payload["damage_type"]).is_equal("kinetic")
	assert_int(deaths[0].payload["kind"]).is_equal(DamageableComponent.DamageSource.PROJECTILE)
	assert_array(lost).is_equal([[enemy.entity_id, &"bled_out"]])
	assert_int(destroyed[0]).is_equal(1)
	_health(soldier).apply_damage(10, enemy.entity_id)
	assert_int(_named(GameEvents.ENTITY_DESTROYED).size()).is_equal(1)


func test_damage_above_the_limit_finishes_it_and_the_kill_stays_with_who_put_it_down() -> void:
	var soldier := _unit(0, 0)
	var enemy := _unit(1, 10, false)
	var finisher := _unit(1, 12, false)
	var hits: Array = []
	_downed(soldier).damaged_while_down.connect(func(amount: int, source: int) -> void: hits.append([amount, source]))
	_put_down(soldier, enemy)
	var damage_events := _named(GameEvents.DAMAGE_APPLIED).size()
	assert_int(_health(soldier).apply_damage(5, finisher.entity_id)).is_equal(0)
	assert_bool(_downed(soldier).is_downed()).is_true()
	assert_int(_downed(soldier).get_downed_damage()).is_equal(5)
	_health(soldier).apply_damage(1, finisher.entity_id, &"blade", DamageableComponent.DamageSource.ATTACK)
	assert_bool(_health(soldier).is_alive()).is_false()
	assert_array(hits).is_equal([[5, finisher.entity_id], [1, finisher.entity_id]])
	assert_int(_named(GameEvents.DAMAGE_APPLIED).size()).is_equal(damage_events)
	var deaths := _named(GameEvents.ENTITY_DESTROYED)
	assert_int(deaths.size()).is_equal(1)
	assert_int(deaths[0].other).is_equal(enemy.entity_id)
	assert_int(deaths[0].payload["finished_by"]).is_equal(finisher.entity_id)
	assert_str(deaths[0].payload["cause"]).is_equal("finished")
	_tick(soldier, 20)
	assert_int(_named(GameEvents.ENTITY_DESTROYED).size()).is_equal(1)


func test_a_medic_in_range_stops_the_timer_and_brings_the_unit_back() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1.5)
	var enemy := _unit(1, 10, false)
	var rescued: Array = []
	_downed(soldier).rescued.connect(func(rescuer: int) -> void: rescued.append(rescuer))
	_put_down(soldier, enemy)
	_tick(soldier, 2)
	assert_str(_downed(soldier).begin_rescue(medic)).is_empty()
	assert_int(_downed(soldier).get_rescuer()).is_equal(medic.entity_id)
	_tick(soldier, 3)
	assert_int(_downed(soldier).get_ticks_left()).is_equal(8)
	assert_int(_downed(soldier).get_rescue_ticks_left()).is_equal(1)
	assert_float(_downed(soldier).get_rescue_progress()).is_equal_approx(0.75, 0.001)
	_tick(soldier)
	assert_array(rescued).is_equal([medic.entity_id])
	assert_bool(_downed(soldier).is_downed()).is_false()
	assert_int(_health(soldier).current_health).is_equal(10)
	assert_int(_downed(soldier).get_rescuer()).is_equal(EntityId.INVALID)
	var back := _named(GameEvents.ENTITY_RESCUED)
	assert_int(back.size()).is_equal(1)
	assert_int(back[0].other).is_equal(medic.entity_id)
	assert_int(back[0].payload["health"]).is_equal(10)
	assert_array(_named(GameEvents.ENTITY_DESTROYED)).is_empty()


func test_who_can_rescue() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1.5)
	var far := _unit(0, 5)
	var enemy := _unit(1, 1, false)
	assert_str(_downed(soldier).check_rescue(medic)).is_equal("not_downed")
	_put_down(soldier, enemy)
	assert_str(_downed(soldier).check_rescue(null)).is_equal("no_rescuer")
	assert_str(_downed(soldier).check_rescue(soldier)).is_equal("rescuer_is_target")
	assert_str(_downed(soldier).check_rescue(enemy)).is_equal("rescuer_hostile")
	assert_str(_downed(soldier).check_rescue(far)).is_equal("out_of_range")
	assert_str(_downed(soldier).begin_rescue(medic)).is_empty()
	assert_str(_downed(soldier).begin_rescue(medic)).is_equal("already_rescuing")
	_put_down(far, enemy)
	far.position = Vector3(1, 0, 0)
	assert_str(_downed(soldier).check_rescue(far)).is_equal("rescuer_downed")


func test_a_killed_rescuer_stops_and_the_timer_runs_on() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1.5, false)
	var enemy := _unit(1, 10, false)
	var stops: Array = []
	_downed(soldier).rescue_interrupted.connect(func(id: int, reason: StringName) -> void: stops.append([id, reason]))
	_put_down(soldier, enemy)
	_downed(soldier).begin_rescue(medic)
	_tick(soldier, 2)
	_health(medic).apply_damage(100, enemy.entity_id)
	_tick(soldier)
	assert_array(stops).is_equal([[medic.entity_id, &"rescuer_dead"]])
	assert_int(_downed(soldier).get_rescuer()).is_equal(EntityId.INVALID)
	assert_int(_downed(soldier).get_ticks_left()).is_equal(9)
	_tick(soldier, 9)
	assert_int(_named(GameEvents.ENTITY_DESTROYED).filter(
		func(e: GameEvent) -> bool: return e.subject == soldier.entity_id).size()).is_equal(1)


func test_a_rescuer_ordered_away_stops_and_the_work_continues_or_restarts() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1.5)
	var enemy := _unit(1, 10, false)
	var stops: Array = []
	_downed(soldier).rescue_interrupted.connect(func(_id: int, reason: StringName) -> void: stops.append(reason))
	_put_down(soldier, enemy)
	_downed(soldier).begin_rescue(medic)
	_tick(soldier, 3)
	medic.position = Vector3(6, 0, 0) # walks away on a move order
	_tick(soldier)
	assert_array(stops).is_equal([&"out_of_range"])
	assert_int(_downed(soldier).get_rescue_ticks_left()).is_equal(1) # continues where it stopped
	medic.position = Vector3(1, 0, 0)
	_downed(soldier).begin_rescue(medic)
	assert_bool(_downed(soldier).end_rescue(medic)).is_true()
	assert_bool(_downed(soldier).end_rescue(medic)).is_false()
	assert_array(stops).is_equal([&"out_of_range", &"stopped"])

	var other := _unit(0, 20, true, true)
	var helper := _unit(0, 21)
	_put_down(other, enemy)
	_downed(other).begin_rescue(helper)
	_tick(other, 3)
	_downed(other).end_rescue(helper)
	assert_int(_downed(other).get_rescue_ticks_left()).is_equal(4) # restarts from zero


func test_two_rescuers_share_the_work_and_the_second_keeps_it_going() -> void:
	var soldier := _unit(0, 0, true, true)
	var first := _unit(0, 1, false)
	var second := _unit(0, -1, false)
	var enemy := _unit(1, 10, false)
	var rescued: Array = []
	_downed(soldier).rescued.connect(func(rescuer: int) -> void: rescued.append(rescuer))
	_put_down(soldier, enemy)
	assert_str(_downed(soldier).begin_rescue(first)).is_empty()
	assert_str(_downed(soldier).begin_rescue(second)).is_empty()
	assert_array(Array(_downed(soldier).get_rescuers())).is_equal([first.entity_id, second.entity_id])
	_tick(soldier, 2)
	first.free()
	_tick(soldier)
	assert_int(_downed(soldier).get_rescuer()).is_equal(second.entity_id)
	assert_int(_downed(soldier).get_rescue_ticks_left()).is_equal(1)
	_tick(soldier)
	assert_array(rescued).is_equal([second.entity_id])


func test_without_a_downed_component_health_at_zero_destroys_as_before() -> void:
	var unit := _unit(0, 0, false)
	var enemy := _unit(1, 10, false)
	_health(unit).apply_damage(60, enemy.entity_id, &"kinetic")
	assert_bool(_health(unit).is_alive()).is_false()
	assert_bool(_health(unit).is_downed()).is_false()
	assert_array(_named(GameEvents.ENTITY_DOWNED)).is_empty()
	var deaths := _named(GameEvents.ENTITY_DESTROYED)
	assert_int(deaths.size()).is_equal(1)
	assert_int(deaths[0].other).is_equal(enemy.entity_id)
	assert_dict(deaths[0].payload).is_equal({"damage_type": &"kinetic", "kind": DamageableComponent.DamageSource.ATTACK})
	assert_bool(DownedComponent.is_entity_downed(unit)).is_false()
	assert_bool(DownedComponent.counts(unit)).is_true()
	assert_bool(DownedComponent.is_targetable(unit)).is_true()


func test_a_downed_unit_takes_no_orders_but_the_rest_of_the_selection_does() -> void:
	var soldier := _unit(0, 0)
	var other := _unit(0, 3)
	var enemy := _unit(1, 10, false)
	_put_down(soldier, enemy)
	var validator := CommandValidator.new()
	var view := registry.view()
	var both := Command.create(Command.MOVE, 0, [soldier.entity_id, other.entity_id] as Array[int], EntityId.INVALID, Vector3(5, 0, 5))
	assert_str(validator.validate(both, view)).is_empty()
	assert_str(validator.recipient_problem(both, soldier.entity_id, view)).is_equal(CommandValidator.REASON_RECIPIENT_DOWNED)
	assert_str(validator.recipient_problem(both, other.entity_id, view)).is_empty()
	var alone := Command.create(Command.MOVE, 0, [soldier.entity_id] as Array[int], EntityId.INVALID, Vector3(5, 0, 5))
	assert_str(validator.validate(alone, view)).is_equal(CommandValidator.REASON_RECIPIENT_DOWNED)
	var cast := Command.create(Command.ABILITY, 0, [soldier.entity_id] as Array[int], EntityId.INVALID, Vector3(5, 0, 5))
	cast.payload = {"slot": 0}
	assert_str(validator.validate(cast, view)).is_equal(CommandValidator.REASON_RECIPIENT_DOWNED)


func test_a_downed_unit_does_not_attack_and_is_not_acquired_but_can_be_finished() -> void:
	var soldier := _unit(0, 0)
	var enemy := _unit(1, 1.5, false)
	var soldier_attack := _attack(soldier, UnitStances.Stance.AGGRESSIVE)
	var enemy_attack := _attack(enemy, UnitStances.Stance.AGGRESSIVE)
	var feed := TargetAcquisitionFeed.new()
	feed.reveal_all()
	feed.bridge.scan_interval = 1
	soldier_attack.acquisition = feed
	enemy_attack.acquisition = feed
	_put_down(soldier, enemy)
	assert_str(soldier_attack.check_target(enemy)).is_equal("attacker_downed")
	assert_int(soldier_attack.try_attack(enemy)).is_equal(0)
	# An explicit attack still reaches the downed unit.
	assert_str(enemy_attack.check_target(soldier)).is_empty()
	for tick in 5:
		feed.step([soldier, enemy], tick)
	assert_object(enemy_attack.get_acquired_target()).is_null()
	assert_object(soldier_attack.get_acquired_target()).is_null()
	assert_bool(_downed(soldier).is_downed()).is_true()
	_downed(soldier).targetable_while_downed = true
	for tick in range(5, 8):
		feed.step([soldier, enemy], tick)
	assert_object(enemy_attack.get_acquired_target()).is_same(soldier)
	soldier_attack.acquisition = null
	enemy_attack.acquisition = null


func _attack(unit: UnitEntity, stance: UnitStances.Stance) -> MeleeAttackComponent:
	var attack := MeleeAttackComponent.new()
	attack.attack_range = 2.0
	attack.damage = 5
	attack.cooldown = 1.0
	attack.stance = stance
	attack.acquisition_radius = 6.0
	unit.get_node("Components").add_child(attack)
	attack.owner = unit
	return attack


func test_a_downed_unit_that_does_not_count_leaves_vision_population_and_match_rules() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1.5)
	var enemy := _unit(1, 10, false)
	var population := PopulationModule.new()
	population.add(soldier.entity_id, 0, 0, 2)
	population.add(medic.entity_id, 0, 0, 1)
	var rules := MatchRulesBridge.new()
	rules.add_team(0, 0, {"type": "elimination"})
	rules.add_team(1, 1, {"type": "elimination"})
	rules.add_entity(soldier.entity_id, 0, PackedStringArray())
	rules.add_entity(medic.entity_id, 0, PackedStringArray())
	rules.add_entity(enemy.entity_id, 1, PackedStringArray())
	var downed := _downed(soldier)
	downed.counts_while_downed = false
	downed.population = population
	downed.match_rules = rules
	assert_bool(DownedComponent.counts(soldier)).is_true()
	_put_down(soldier, enemy)
	assert_bool(DownedComponent.counts(soldier)).is_false()
	assert_int(population.used(0)).is_equal(1)
	rules.commit(1)
	assert_int(rules.get_alive(0)).is_equal(1)
	downed.begin_rescue(medic)
	_tick(soldier, 4)
	assert_bool(DownedComponent.counts(soldier)).is_true()
	assert_int(population.used(0)).is_equal(3)
	rules.commit(2)
	assert_int(rules.get_alive(0)).is_equal(2)
	# Counting (the default): nothing changes while down.
	var other := _unit(0, 5)
	population.add(other.entity_id, 0, 0, 4)
	_downed(other).population = population
	_put_down(other, enemy)
	assert_int(population.used(0)).is_equal(7)
	assert_bool(DownedComponent.counts(other)).is_true()


func test_vision_drops_a_downed_viewer_that_does_not_count() -> void:
	var vision: VisionManager = load("res://addons/cohors/features/vision/vision_manager.tscn").instantiate()
	vision.fog_size = Vector2i(40, 40)
	vision.auto_step = false
	add_child(vision)
	nodes.append(vision)
	var soldier := _unit(0, 4)
	soldier.sight_range = 3
	var enemy := _unit(1, 30, false)
	vision.step_backend()
	assert_bool(_viewer_ids(vision).has(soldier.entity_id)).is_true()
	_downed(soldier).counts_while_downed = false
	_put_down(soldier, enemy)
	vision.step_backend()
	assert_bool(_viewer_ids(vision).has(soldier.entity_id)).is_false()


func _viewer_ids(vision: VisionManager) -> Array:
	return vision.get_viewers().map(func(v: Dictionary) -> int: return v["id"])


# #474 review: going down ends the move in progress, so the unit stays where it fell.
func test_going_down_stops_the_unit() -> void:
	var soldier := _unit(0, 0)
	var enemy := _unit(1, 10, false)
	soldier.mover.request(Vector3(20, 0, 0))  # a move order in progress (pending its path)
	assert_bool(soldier.is_moving()).is_true()
	_put_down(soldier, enemy)
	assert_bool(soldier.is_moving()).is_false()


# #474 review: the component's bookkeeping runs before ENTITY_DOWNED, so a subscriber's rescue is kept.
func test_a_rescue_begun_by_an_entity_downed_subscriber_is_kept() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1.5)
	var enemy := _unit(1, 10, false)
	var started: Array[String] = []
	channel.subscribe(func(e: GameEvent) -> void:
		if e.name == GameEvents.ENTITY_DOWNED and e.subject == soldier.entity_id:
			started.append(_downed(soldier).begin_rescue(medic)))
	_put_down(soldier, enemy)
	assert_array(started).is_equal([""])
	assert_array(Array(_downed(soldier).get_rescuers())).is_equal([medic.entity_id])
	# The rescuer is checked every tick like any other: walking out of range stops it.
	medic.position = Vector3(8, 0, 0)
	var reasons: Array[StringName] = []
	_downed(soldier).rescue_interrupted.connect(func(_id: int, reason: StringName) -> void: reasons.append(reason))
	_tick(soldier, 4)
	assert_array(reasons).is_equal([&"out_of_range"])
	assert_bool(_downed(soldier).is_downed()).is_true()


# #474 review: a rescuer whose team changes during the rescue stops (rescuer_hostile).
func test_a_rescuer_that_changes_team_stops() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1.5)
	var enemy := _unit(1, 10, false)
	_put_down(soldier, enemy)
	var reasons: Array[StringName] = []
	_downed(soldier).rescue_interrupted.connect(func(_id: int, reason: StringName) -> void: reasons.append(reason))
	assert_str(_downed(soldier).begin_rescue(medic)).is_empty()
	medic.team = 1
	_tick(soldier)
	assert_array(reasons).is_equal([&"rescuer_hostile"])
	assert_bool(_downed(soldier).is_downed()).is_true()


# #474 review: the rescue puts back what going down took out of the counts, even if counts_while_downed changed.
func test_a_rescue_restores_the_counts_it_excluded_after_the_flag_changed() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1.5)
	var enemy := _unit(1, 10, false)
	var population := PopulationModule.new()
	population.add(soldier.entity_id, 0, 0, 2)
	var downed := _downed(soldier)
	downed.counts_while_downed = false
	downed.population = population
	_put_down(soldier, enemy)
	assert_int(population.used(0)).is_equal(0)
	downed.counts_while_downed = true
	downed.begin_rescue(medic)
	_tick(soldier, 4)
	assert_int(population.used(0)).is_equal(2)


# #474 review: rescue progress stays in 0..1 when rescue_ticks drops below the work already done.
func test_rescue_progress_stays_in_range_when_the_work_needed_drops() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1.5)
	var enemy := _unit(1, 10, false)
	_put_down(soldier, enemy)
	_downed(soldier).begin_rescue(medic)
	_tick(soldier, 3)
	_downed(soldier).rescue_ticks = 1
	assert_float(_downed(soldier).get_rescue_progress()).is_equal(1.0)
	assert_int(_downed(soldier).get_rescue_ticks_left()).is_equal(0)


# #474 review: the node signal comes after the event, so a `downed` handler that finishes the unit publishes
# ENTITY_DESTROYED after ENTITY_DOWNED.
func test_a_downed_handler_that_finishes_the_unit_keeps_the_event_order() -> void:
	var soldier := _unit(0, 0)
	var enemy := _unit(1, 10, false)
	_downed(soldier).downed.connect(func(_source: int) -> void:
		_health(soldier).apply_damage(6, enemy.entity_id))
	_health(soldier).apply_damage(60, enemy.entity_id)
	var names := events.filter(func(e: GameEvent) -> bool:
		return e.name == GameEvents.ENTITY_DOWNED or e.name == GameEvents.ENTITY_DESTROYED).map(
		func(e: GameEvent) -> StringName: return e.name)
	assert_array(names).is_equal([GameEvents.ENTITY_DOWNED, GameEvents.ENTITY_DESTROYED])


# #474 review: a rescue_interrupted handler that ends another rescue does not break the tick.
func test_an_interruption_handler_that_ends_another_rescue_is_safe() -> void:
	var soldier := _unit(0, 0)
	var first := _unit(0, 1.5)
	var second := _unit(0, -1.5)
	var enemy := _unit(1, 10, false)
	_put_down(soldier, enemy)
	assert_str(_downed(soldier).begin_rescue(first)).is_empty()
	assert_str(_downed(soldier).begin_rescue(second)).is_empty()
	_downed(soldier).rescue_interrupted.connect(func(id: int, _reason: StringName) -> void:
		if id == first.entity_id:
			_downed(soldier).end_rescue(second))
	first.position = Vector3(8, 0, 0)
	_tick(soldier)
	assert_array(Array(_downed(soldier).get_rescuers())).is_empty()
	assert_bool(_downed(soldier).is_downed()).is_true()


# #474 review: going down drops the attack's acquisition, so it starts afresh after a quick rescue.
func test_going_down_resets_the_attack_acquisition() -> void:
	var soldier := _unit(0, 0)
	var enemy := _unit(1, 10, false)
	var attack := _attack(soldier, UnitStances.Stance.AGGRESSIVE)
	attack.follow_acquisition(UnitStances.Action.CHASE, enemy, Vector2(10, 0))
	_put_down(soldier, enemy)
	assert_int(attack._acquisition_action).is_equal(UnitStances.Action.IDLE)
	assert_object(attack._acquired).is_null()


func test_a_transport_carries_a_downed_unit_and_reports_its_loss() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1)
	var truck := _unit(0, 1, false)
	var enemy := _unit(1, 10, false)
	var containment := ContainmentBridge.new()
	containment.register_container(truck.entity_id, 2, true, false)
	var left: Array = []
	containment.occupant_left.connect(func(_c: int, occupant: int, kind: String, _p: Variant) -> void: left.append([occupant, kind]))
	channel.subscribe(func(e: GameEvent) -> void:
		if e.name == GameEvents.ENTITY_DESTROYED:
			containment.notify_destroyed(e.subject))
	_downed(soldier).containment = containment
	_put_down(soldier, enemy)
	_downed(soldier).begin_rescue(medic)
	assert_str(containment.enter(truck.entity_id, soldier.entity_id)).is_empty()
	_tick(soldier)
	assert_str(_downed(soldier).check_rescue(medic)).is_equal("contained")
	assert_int(_downed(soldier).get_rescuer()).is_equal(EntityId.INVALID)
	_tick(soldier, 12)
	assert_array(left).is_equal([[soldier.entity_id, "destroyed"]])
	assert_int(_named(GameEvents.ENTITY_DESTROYED).size()).is_equal(1)


# #478: the events of a loss after the component left, with the subject, the killer, the cause and the finisher.
func _losses_of(unit: Node) -> Array:
	return _named(GameEvents.ENTITY_DESTROYED).filter(func(e: GameEvent) -> bool: return e.subject == unit.entity_id) \
		.map(func(e: GameEvent) -> Array: return [e.other, e.payload["cause"], e.payload["finished_by"]])


func test_freeing_the_component_while_down_loses_the_unit_once() -> void:
	var soldier := _unit(0, 0)
	var medic := _unit(0, 1.5)
	var enemy := _unit(1, 10, false)
	var population := PopulationModule.new()
	population.add(soldier.entity_id, 0, 0, 2)
	population.add(medic.entity_id, 0, 0, 1)
	var rules := MatchRulesBridge.new()
	rules.add_team(0, 0, {"type": "elimination"})
	rules.add_team(1, 1, {"type": "elimination"})
	rules.add_entity(soldier.entity_id, 0, PackedStringArray())
	rules.add_entity(medic.entity_id, 0, PackedStringArray())
	rules.add_entity(enemy.entity_id, 1, PackedStringArray())
	# The host removes a destroyed entity from the counts as usual.
	channel.subscribe(func(e: GameEvent) -> void:
		if e.name == GameEvents.ENTITY_DESTROYED:
			population.remove(e.subject)
			rules.report_destroyed(e.subject))
	var downed := _downed(soldier)
	downed.counts_while_downed = false
	downed.population = population
	downed.match_rules = rules
	var health := _health(soldier)
	var destroyed := [0]
	health.on_destroyed.connect(func() -> void: destroyed[0] += 1)
	_put_down(soldier, enemy)
	downed.begin_rescue(medic)
	_tick(soldier, 2)
	assert_int(population.used(0)).is_equal(1)
	downed.free()
	await get_tree().process_frame
	assert_array(_losses_of(soldier)).is_equal([[enemy.entity_id, &"component_removed", EntityId.INVALID]])
	assert_int(destroyed[0]).is_equal(1)
	assert_bool(health.is_alive()).is_false()
	assert_bool(health.is_downed()).is_false()
	assert_bool(DownedComponent.is_entity_downed(soldier)).is_false()
	assert_int(population.used(0)).is_equal(1)
	rules.commit(1)
	assert_int(rules.get_alive(0)).is_equal(1)
	# No further ticks or losses: the episode is over.
	assert_int(health.tick_downed()["outcome"]).is_equal(0)
	assert_int(health.apply_damage(10, enemy.entity_id)).is_equal(0)
	await get_tree().process_frame
	assert_int(_named(GameEvents.ENTITY_DESTROYED).size()).is_equal(1)
	assert_int(destroyed[0]).is_equal(1)


func test_a_component_removed_and_kept_out_reports_the_loss() -> void:
	var soldier := _unit(0, 0)
	var enemy := _unit(1, 10, false)
	var downed := _downed(soldier)
	var lost: Array = []
	downed.lost.connect(func(killer: int, cause: StringName) -> void: lost.append([killer, cause]))
	_put_down(soldier, enemy)
	downed.get_parent().remove_child(downed)
	nodes.append(downed)
	await get_tree().process_frame
	assert_array(lost).is_equal([[enemy.entity_id, &"component_removed"]])
	assert_array(_losses_of(soldier)).is_equal([[enemy.entity_id, &"component_removed", EntityId.INVALID]])
	assert_bool(_health(soldier).is_alive()).is_false()
	downed.tick()
	await get_tree().process_frame
	assert_int(lost.size()).is_equal(1)
	assert_int(_named(GameEvents.ENTITY_DESTROYED).size()).is_equal(1)


func test_reparenting_the_component_while_down_keeps_the_episode() -> void:
	var soldier := _unit(0, 0)
	var enemy := _unit(1, 10, false)
	var downed := _downed(soldier)
	var lost: Array = []
	downed.lost.connect(func(killer: int, cause: StringName) -> void: lost.append([killer, cause]))
	_put_down(soldier, enemy)
	_tick(soldier, 3)
	var components := downed.get_parent()
	var other := Node.new()
	soldier.add_child(other)
	# Out and back within one frame: reparent() twice, then remove_child and add_child.
	downed.reparent(other)
	downed.reparent(components)
	downed.owner = soldier
	await get_tree().process_frame
	assert_bool(downed.is_downed()).is_true()
	assert_bool(DownedComponent.is_entity_downed(soldier)).is_true()
	assert_int(downed.get_ticks_left()).is_equal(7)
	assert_array(_named(GameEvents.ENTITY_DESTROYED)).is_empty()
	components.remove_child(downed)
	components.add_child(downed)
	downed.owner = soldier
	await get_tree().process_frame
	assert_bool(downed.is_downed()).is_true()
	assert_array(_named(GameEvents.ENTITY_DESTROYED)).is_empty()
	downed.tick()
	assert_int(downed.get_ticks_left()).is_equal(6)
	downed.tick()
	_tick(soldier, 6)
	assert_array(lost).is_equal([[enemy.entity_id, &"bled_out"]])
	assert_array(_losses_of(soldier)).is_equal([[enemy.entity_id, &"bled_out", EntityId.INVALID]])


func test_an_entity_out_of_the_tree_keeps_its_episode_and_loses_it_without_the_component() -> void:
	var soldier := _unit(0, 0)
	var enemy := _unit(1, 10, false)
	_put_down(soldier, enemy)
	remove_child(soldier)
	await get_tree().process_frame
	add_child(soldier)
	await get_tree().process_frame
	assert_bool(_downed(soldier).is_downed()).is_true()
	assert_array(_named(GameEvents.ENTITY_DESTROYED)).is_empty()
	# Out of the tree again, the component freed meanwhile: back in the tree, nothing ticks it, so it is lost.
	remove_child(soldier)
	_downed(soldier).free()
	await get_tree().process_frame
	assert_array(_named(GameEvents.ENTITY_DESTROYED)).is_empty()
	add_child(soldier)
	await get_tree().process_frame
	assert_array(_losses_of(soldier)).is_equal([[enemy.entity_id, &"component_removed", EntityId.INVALID]])
