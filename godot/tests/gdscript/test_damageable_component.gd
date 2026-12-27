extends GdUnitTestSuite
## M6-01: DamageableComponent delegates to the C# damage model and keeps the old signals. #445: the maximum
## health changes in place with a policy for current health.

var entity: BaseEntity
var damageable: DamageableComponent
var channel: EventChannel
var events: Array[GameEvent] = []
var damage_signals: Array[int] = []
var destroyed_count := 0
var max_signals: Array = []
var _extra: Array[Node] = []


func before_test() -> void:
	events.clear()
	damage_signals.clear()
	destroyed_count = 0
	max_signals.clear()
	entity = BaseEntity.new()
	entity._entity_id = EntityId.pack(3, 1)
	damageable = DamageableComponent.new()
	damageable.max_health = 10
	channel = EventChannel.new()
	channel.warn_without_listeners = false
	channel.subscribe(func(event: GameEvent) -> void: events.append(event))
	damageable.event_channel = channel
	damageable.on_damage.connect(func(amount: int) -> void: damage_signals.append(amount))
	damageable.on_destroyed.connect(func() -> void: destroyed_count += 1)
	damageable.max_health_changed.connect(func(maximum: int, current: int) -> void: max_signals.append([maximum, current]))
	entity.add_child(damageable)
	damageable.owner = entity
	add_child(entity)  # _ready runs with the owner set


func after_test() -> void:
	remove_child(entity)
	entity.free()
	for host in _extra:
		host.free()
	_extra.clear()


func test_overkill_returns_remaining_health_and_destroys_once() -> void:
	assert_int(damageable.apply_damage(4)).is_equal(4)
	assert_int(damageable.apply_damage(100)).is_equal(6)
	assert_int(damageable.apply_damage(5)).is_equal(0)
	assert_int(damageable.current_health).is_equal(0)
	assert_bool(damageable.is_alive()).is_false()
	assert_int(destroyed_count).is_equal(1)
	assert_array(damage_signals).contains_exactly([4, 6])


func test_events_carry_amount_and_destruction() -> void:
	damageable.apply_damage(30, EntityId.pack(9, 1))
	damageable.apply_damage(5)
	assert_int(events.size()).is_equal(2)
	assert_str(events[0].name).is_equal(GameEvents.DAMAGE_APPLIED)
	assert_int(events[0].subject).is_equal(EntityId.pack(3, 1))
	assert_int(events[0].other).is_equal(EntityId.pack(9, 1))
	assert_int(events[0].payload["amount"]).is_equal(10)
	assert_int(events[0].payload["overkill"]).is_equal(20)
	assert_str(events[1].name).is_equal(GameEvents.ENTITY_DESTROYED)


func test_zero_negative_and_repair() -> void:
	assert_int(damageable.apply_damage(0)).is_equal(0)
	assert_int(damageable.apply_damage(-3)).is_equal(0)
	assert_int(events.size()).is_equal(0)
	damageable.apply_damage(3)
	assert_int(damageable.repair(100)).is_equal(3)
	assert_int(damageable.current_health).is_equal(10)


func test_untyped_hit_reports_an_empty_damage_type_and_the_attack_kind() -> void:
	damageable.apply_damage(3, EntityId.pack(9, 1))
	assert_int(events.size()).is_equal(1)
	assert_that(events[0].payload["damage_type"]).is_equal(&"")
	assert_int(events[0].payload["kind"]).is_equal(DamageableComponent.DamageSource.ATTACK)


func test_typed_hits_report_their_damage_type_and_each_source_kind() -> void:
	var kinds := [
		DamageableComponent.DamageSource.ATTACK, DamageableComponent.DamageSource.PROJECTILE,
		DamageableComponent.DamageSource.ABILITY, DamageableComponent.DamageSource.AREA,
	]
	var types := [&"blade", &"bullet", &"bolt", &"blast"]
	for i in kinds.size():
		damageable.apply_damage(1, EntityId.pack(9, 1), types[i], kinds[i])
	assert_int(events.size()).is_equal(4)
	for i in kinds.size():
		assert_str(events[i].name).is_equal(GameEvents.DAMAGE_APPLIED)
		assert_that(events[i].payload["damage_type"]).is_equal(types[i])
		assert_bool(events[i].payload["damage_type"] is StringName).is_true()
		assert_int(events[i].payload["kind"]).is_equal(kinds[i])


func test_entity_destroyed_carries_the_killing_hit() -> void:
	damageable.apply_damage(4, EntityId.pack(9, 1), &"bullet", DamageableComponent.DamageSource.PROJECTILE)
	damageable.apply_damage(50, EntityId.pack(9, 1), &"blast", DamageableComponent.DamageSource.AREA)
	assert_int(events.size()).is_equal(3)
	assert_str(events[2].name).is_equal(GameEvents.ENTITY_DESTROYED)
	assert_int(events[2].other).is_equal(EntityId.pack(9, 1))
	assert_that(events[2].payload["damage_type"]).is_equal(&"blast")
	assert_int(events[2].payload["kind"]).is_equal(DamageableComponent.DamageSource.AREA)


func test_a_listener_reading_only_the_old_keys_is_unaffected() -> void:
	var seen: Array = []
	channel.subscribe(func(event: GameEvent) -> void:
		if event.name == GameEvents.DAMAGE_APPLIED:
			seen.append([event.payload["amount"], event.payload["overkill"], event.payload["remaining"]]))
	damageable.apply_damage(4, EntityId.pack(9, 1), &"bullet", DamageableComponent.DamageSource.PROJECTILE)
	damageable.apply_damage(9)
	assert_array(seen).is_equal([[4, 0, 6], [6, 3, 0]])
	assert_str(GameEvents.check_requirements(events[0])).is_empty()
	assert_str(GameEvents.check_requirements(events[2])).is_empty()


const KEEP_AMOUNT := DamageableComponent.MaxHealthPolicy.KEEP_AMOUNT
const KEEP_RATIO := DamageableComponent.MaxHealthPolicy.KEEP_RATIO
const ADD_DIFFERENCE := DamageableComponent.MaxHealthPolicy.ADD_DIFFERENCE


## From a maximum of 10, at full health (10), damaged (4) and dead (0): the current health after each change.
func test_each_policy_raised_and_lowered_at_full_damaged_and_dead() -> void:
	var cases := [
		# policy, new maximum, [after at 10, after at 4, after at 0]
		[KEEP_AMOUNT, 20, [10, 4, 0]], [KEEP_AMOUNT, 5, [5, 4, 0]],
		[KEEP_RATIO, 20, [20, 8, 0]], [KEEP_RATIO, 5, [5, 2, 0]],
		[ADD_DIFFERENCE, 20, [20, 14, 0]], [ADD_DIFFERENCE, 5, [5, 1, 0]],
	]
	var starts := [10, 4, 0]
	for row: Array in cases:
		for i in starts.size():
			var health := _fresh(10)
			health.apply_damage(10 - starts[i])
			health.set_max_health(row[1], row[0])
			var label := "policy %d, 10 -> %d at %d" % [row[0], row[1], starts[i]]
			assert_int(health.current_health).override_failure_message(label).is_equal(row[2][i])
			assert_int(health.max_health).override_failure_message(label).is_equal(row[1])
			assert_bool(health.is_alive()).override_failure_message(label).is_equal(starts[i] > 0)


func test_setting_the_property_after_ready_keeps_the_ratio() -> void:
	damageable.apply_damage(5)
	damageable.max_health = 30
	assert_int(damageable.current_health).is_equal(15)
	assert_int(damageable.max_health).is_equal(30)
	assert_array(max_signals).is_equal([[30, 15]])


func test_a_change_publishes_max_health_changed_and_no_damage_event() -> void:
	damageable.apply_damage(6)
	events.clear()
	damage_signals.clear()
	damageable.set_max_health(5, ADD_DIFFERENCE)
	assert_int(damageable.current_health).is_equal(1)
	assert_bool(damageable.is_alive()).is_true()
	assert_array(damage_signals).is_empty()
	assert_int(destroyed_count).is_equal(0)
	assert_int(events.size()).is_equal(1)
	var event := events[0]
	assert_str(event.name).is_equal(GameEvents.MAX_HEALTH_CHANGED)
	assert_str(event.validate()).is_empty()
	assert_int(event.subject).is_equal(EntityId.pack(3, 1))
	assert_dict(event.payload).is_equal({
		"max_health": 5, "current_health": 1, "previous_max_health": 10, "previous_health": 4,
	})
	# The same value changes nothing and says nothing.
	damageable.set_max_health(5, KEEP_RATIO)
	assert_int(events.size()).is_equal(1)
	assert_array(max_signals).is_equal([[5, 1]])


func test_a_living_entity_keeps_at_least_one_and_a_dead_one_stays_dead() -> void:
	damageable.set_max_health(0, KEEP_RATIO)
	assert_int(damageable.max_health).is_equal(1)
	assert_int(damageable.current_health).is_equal(1)
	damageable.apply_damage(5)
	damageable.set_max_health(50, ADD_DIFFERENCE)
	assert_bool(damageable.is_alive()).is_false()
	assert_int(damageable.current_health).is_equal(0)
	assert_int(damageable.repair(10)).is_equal(0)
	assert_int(destroyed_count).is_equal(1)


func test_before_ready_the_entity_starts_full_at_the_new_maximum() -> void:
	var health := DamageableComponent.new()
	health.max_health = 10
	health.set_max_health(40, KEEP_AMOUNT)
	var host := BaseEntity.new()
	host._entity_id = EntityId.pack(4, 1)
	host.add_child(health)
	health.owner = host
	add_child(host)
	assert_int(health.current_health).is_equal(40)
	assert_int(health.max_health).is_equal(40)
	remove_child(host)
	host.free()


func _fresh(maximum: int) -> DamageableComponent:
	var host := BaseEntity.new()
	host._entity_id = EntityId.pack(5 + _extra.size(), 1)
	var health := DamageableComponent.new()
	health.max_health = maximum
	host.add_child(health)
	health.owner = host
	add_child(host)
	_extra.append(host)
	return health


## Review of #445: a handler that changes the maximum again publishes its own transition after the outer one.
func test_a_reentrant_handler_keeps_each_transition_in_order() -> void:
	damageable.max_health_changed.connect(func(maximum: int, _current: int) -> void:
		if maximum == 20:
			damageable.set_max_health(30, ADD_DIFFERENCE))
	damageable.set_max_health(20, ADD_DIFFERENCE)
	var changes: Array = events.filter(func(e: GameEvent) -> bool: return e.name == GameEvents.MAX_HEALTH_CHANGED) \
		.map(func(e: GameEvent) -> Array: return [e.payload["previous_max_health"], e.payload["previous_health"],
			e.payload["max_health"], e.payload["current_health"]])
	assert_array(changes).is_equal([[10, 10, 20, 20], [20, 20, 30, 30]])
	assert_array(max_signals).is_equal([[20, 20], [30, 30]])
	assert_int(damageable.max_health).is_equal(30)


## Review of #445: a negative maximum set before _ready reads back as the model's 0.
func test_a_negative_maximum_before_ready_reads_the_model() -> void:
	var health := _fresh(-5)
	assert_int(health.max_health).is_equal(0)
	assert_bool(health.is_alive()).is_false()


## Review of #445: a MAX_HEALTH_CHANGED subscriber that changes the maximum again is announced after the
## change in progress, so the signal ends on the model's values.
func test_a_reentrant_event_subscriber_keeps_each_transition_in_order() -> void:
	channel.subscribe(func(event: GameEvent) -> void:
		if event.name == GameEvents.MAX_HEALTH_CHANGED and event.payload["max_health"] == 20:
			damageable.set_max_health(30, ADD_DIFFERENCE))
	damageable.set_max_health(20, ADD_DIFFERENCE)
	var changes: Array = events.filter(func(e: GameEvent) -> bool: return e.name == GameEvents.MAX_HEALTH_CHANGED) \
		.map(func(e: GameEvent) -> Array: return [e.payload["previous_max_health"], e.payload["max_health"]])
	assert_array(changes).is_equal([[10, 20], [20, 30]])
	assert_array(max_signals).is_equal([[20, 20], [30, 30]])
	assert_array(max_signals[-1]).is_equal([damageable.max_health, damageable.current_health])
