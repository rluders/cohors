extends GdUnitTestSuite
## M6-01: DamageableComponent delegates to the C# damage model and keeps the old signals.

var entity: BaseEntity
var damageable: DamageableComponent
var channel: EventChannel
var events: Array[GameEvent] = []
var damage_signals: Array[int] = []
var destroyed_count := 0


func before_test() -> void:
	events.clear()
	damage_signals.clear()
	destroyed_count = 0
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
	entity.add_child(damageable)
	damageable.owner = entity
	add_child(entity)  # _ready runs with the owner set


func after_test() -> void:
	remove_child(entity)
	entity.free()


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
