extends GdUnitTestSuite
## #378: absorption layers on the Node path. ShieldComponent adds a layer to the entity's DamageableComponent:
## it absorbs before health, its overflow reaches health (or not), it regenerates after a delay, it is broken and
## restored once each, typed hits resolve against its own armor class, attributes change its maximum, the events
## reach the combat channel, and an entity without a shield is unchanged. #393: DAMAGE_ABSORBED and SHIELD_BROKEN
## carry the hit's damage_type and kind.

const ENTITY := 0x1_0000_0007
const ATTACKER := 0x1_0000_0009

var _units: Array[Node] = []
var _events: Array[GameEvent] = []
var _channel: EventChannel


func before_test() -> void:
	_channel = EventChannel.new()
	_channel.domain = &"combat"
	_channel.subscribe(func(e: GameEvent) -> void: _events.append(e))


func after_test() -> void:
	for unit in _units:
		if is_instance_valid(unit):
			unit.free()
	_units.clear()
	_events.clear()


static func _host_script() -> GDScript:
	var script := GDScript.new()
	script.source_code = "extends Node\nvar entity_id := 0\nvar team := 1\n"
	script.reload()
	return script


func _table() -> DamageTypeMatrixResource:
	var table := DamageTypeMatrixResource.new()
	table.DamageTypes = PackedStringArray(["kinetic", "energy"])
	table.ArmorClasses = PackedStringArray(["heavy", "plasma"])
	# kinetic: heavy 0.5, plasma 0.5; energy: heavy 1.5, plasma 2.
	table.Multipliers = PackedFloat32Array([0.5, 0.5, 1.5, 2.0])
	return table


## An entity with 100 health and, unless `shield_max` is negative, one ShieldComponent ticked by hand.
func _unit(shield_max := 20, regen := 0.0, delay := 0.0, table: DamageTypeMatrixResource = null,
		shield_armor := &"", stops := false) -> Node:
	var unit := Node.new()
	unit.set_script(_host_script())
	unit.entity_id = ENTITY
	var components := Node.new()
	components.name = "Components"
	unit.add_child(components)
	var health := DamageableComponent.new()
	health.max_health = 100
	health.event_channel = _channel
	health.damage_types = table
	health.armor_class = &"heavy" if table != null else &""
	components.add_child(health)
	health.owner = unit
	if shield_max >= 0:
		var shield := ShieldComponent.new()
		shield.max_shield = shield_max
		shield.regeneration_per_second = regen
		shield.regeneration_delay = delay
		shield.armor_class = shield_armor
		shield.stops_overflow = stops
		shield.auto_step = false
		components.add_child(shield)
		shield.owner = unit
	add_child(unit)
	_units.append(unit)
	return unit


func _health(unit: Node) -> DamageableComponent:
	return BaseComponent.find_on(unit, DamageableComponent) as DamageableComponent


func _shield(unit: Node) -> ShieldComponent:
	return BaseComponent.find_on(unit, ShieldComponent) as ShieldComponent


func _named(event_name: StringName) -> Array[GameEvent]:
	return _events.filter(func(e: GameEvent) -> bool: return e.name == event_name)


func test_the_shield_absorbs_then_overflow_reaches_health() -> void:
	var unit := _unit(20)
	var shield := _shield(unit)
	var hits: Array = []
	shield.hit.connect(func(absorbed: int, source: int) -> void: hits.append([absorbed, source]))
	assert_int(_health(unit).apply_damage(15, ATTACKER)).is_equal(0)
	assert_int(shield.get_current()).is_equal(5)
	assert_float(shield.get_fraction()).is_equal_approx(0.25, 0.0001)
	assert_int(_health(unit).apply_damage(15, ATTACKER)).is_equal(10)
	assert_int(_health(unit).current_health).is_equal(90)
	assert_array(hits).is_equal([[15, ATTACKER], [5, ATTACKER]])
	var absorbed := _named(GameEvents.DAMAGE_ABSORBED)
	assert_int(absorbed.size()).is_equal(2)
	assert_int(absorbed[1].payload["amount"]).is_equal(5)
	assert_int(absorbed[1].payload["layer"]).is_equal(shield.get_layer_key())
	assert_int(absorbed[1].subject).is_equal(ENTITY)
	assert_str(absorbed[1].validate()).is_empty()
	# DAMAGE_APPLIED keeps meaning "health removed": only the overflow.
	var applied := _named(GameEvents.DAMAGE_APPLIED)
	assert_int(applied.size()).is_equal(1)
	assert_int(applied[0].payload["amount"]).is_equal(10)


func test_stops_overflow_keeps_the_breaking_hit_off_health() -> void:
	var unit := _unit(20, 0.0, 0.0, null, &"", true)
	assert_int(_health(unit).apply_damage(50)).is_equal(0)
	assert_int(_health(unit).current_health).is_equal(100)
	assert_bool(_shield(unit).is_broken()).is_true()


func test_broken_and_restored_once_each_after_the_delay() -> void:
	var unit := _unit(10, 4.0, 1.0)
	var shield := _shield(unit)
	var broken: Array = []
	var restored := [0]
	shield.broken.connect(func(source: int) -> void: broken.append(source))
	shield.restored.connect(func() -> void: restored[0] += 1)
	_health(unit).apply_damage(10, ATTACKER)
	_health(unit).apply_damage(5, ATTACKER)
	assert_array(broken).is_equal([ATTACKER])
	assert_int(_named(GameEvents.SHIELD_BROKEN).size()).is_equal(1)
	for i in 4:
		shield.tick(0.25)
	assert_int(shield.get_current()).is_equal(0)
	assert_int(restored[0]).is_equal(0)
	for i in 12:
		shield.tick(0.25)
	assert_int(shield.get_current()).is_equal(10)
	assert_int(restored[0]).is_equal(1)
	var events := _named(GameEvents.SHIELD_RESTORED)
	assert_int(events.size()).is_equal(1)
	assert_str(events[0].validate()).is_empty()


func test_typed_hits_resolve_against_the_shield_class_then_the_armor() -> void:
	var unit := _unit(10, 0.0, 0.0, _table(), &"plasma")
	# Energy 10 is 20 against plasma: the shield takes 10 and breaks, half the raw hit (5) goes on and is
	# 7.5 -> 8 against the heavy armor.
	assert_int(_health(unit).apply_damage(10, EntityId.INVALID, &"energy")).is_equal(8)
	assert_int(_health(unit).current_health).is_equal(92)


## #445: changing the maximum health keeps the shield, its current amount and its armor class, and the table.
func test_the_shield_survives_a_change_of_the_maximum_health() -> void:
	var unit := _unit(20, 0.0, 0.0, _table(), &"plasma")
	var health := _health(unit)
	var shield := _shield(unit)
	assert_int(health.apply_damage(10, EntityId.INVALID, &"kinetic")).is_equal(0)  # 5 against plasma
	assert_int(shield.get_current()).is_equal(15)
	health.set_max_health(150, DamageableComponent.MaxHealthPolicy.ADD_DIFFERENCE)
	assert_int(health.current_health).is_equal(150)
	assert_int(shield.get_current()).is_equal(15)
	assert_int(shield.get_maximum()).is_equal(20)
	# Energy 10 is 20 against plasma: 15 breaks the shield, a quarter of the raw hit (3) goes on, 4.5 -> 5 against heavy.
	assert_int(health.apply_damage(10, EntityId.INVALID, &"energy")).is_equal(5)
	assert_int(health.current_health).is_equal(145)


func test_attributes_change_the_maximum() -> void:
	var attributes := AttributeBridge.new()
	assert_str(attributes.configure([
		{"id": 0, "key": "shield_max", "unit": "", "default": 0.0, "min": 0.0, "max": 1000.0},
	])).is_empty()
	var unit := _unit(20)
	var shield := _shield(unit)
	assert_str(shield.bind_attributes(attributes, "missing")).is_equal("UnknownAttribute")
	assert_str(shield.bind_attributes(attributes, "shield_max")).is_empty()
	assert_int(attributes.add_modifier_batch(PackedInt64Array([ENTITY]), 0, 1, 1.5, 1, 0, 0, -1).size()).is_equal(1)
	shield.tick(0.0)
	assert_int(shield.get_maximum()).is_equal(30)
	assert_int(shield.get_current()).is_equal(30)


func test_an_entity_without_a_shield_is_unchanged() -> void:
	var unit := _unit(-1)
	assert_int(_health(unit).apply_damage(15)).is_equal(15)
	assert_int(_named(GameEvents.DAMAGE_ABSORBED).size()).is_equal(0)
	assert_int(_named(GameEvents.DAMAGE_APPLIED).size()).is_equal(1)


func test_a_fully_absorbed_typed_hit_reports_its_damage_type_and_kind() -> void:
	var unit := _unit(30)
	assert_int(_health(unit).apply_damage(12, ATTACKER, &"energy", DamageableComponent.DamageSource.PROJECTILE)) \
			.is_equal(0)
	assert_int(_named(GameEvents.DAMAGE_APPLIED).size()).is_equal(0)
	var absorbed := _named(GameEvents.DAMAGE_ABSORBED)
	assert_int(absorbed.size()).is_equal(1)
	assert_that(absorbed[0].payload["damage_type"]).is_equal(&"energy")
	assert_bool(absorbed[0].payload["damage_type"] is StringName).is_true()
	assert_int(absorbed[0].payload["kind"]).is_equal(DamageableComponent.DamageSource.PROJECTILE)
	assert_int(_named(GameEvents.SHIELD_BROKEN).size()).is_equal(0)


func test_the_breaking_hit_reports_its_damage_type_and_kind() -> void:
	var unit := _unit(10)
	_health(unit).apply_damage(25, ATTACKER, &"kinetic", DamageableComponent.DamageSource.ABILITY)
	var broken := _named(GameEvents.SHIELD_BROKEN)
	assert_int(broken.size()).is_equal(1)
	assert_int(broken[0].other).is_equal(ATTACKER)
	assert_that(broken[0].payload["damage_type"]).is_equal(&"kinetic")
	assert_int(broken[0].payload["kind"]).is_equal(DamageableComponent.DamageSource.ABILITY)
	assert_str(broken[0].validate()).is_empty()
	var absorbed := _named(GameEvents.DAMAGE_ABSORBED)
	assert_that(absorbed[0].payload["damage_type"]).is_equal(&"kinetic")
	assert_int(absorbed[0].payload["kind"]).is_equal(DamageableComponent.DamageSource.ABILITY)


func test_each_source_kind_and_an_untyped_hit_reach_the_layer_events() -> void:
	var kinds := [
		DamageableComponent.DamageSource.ATTACK, DamageableComponent.DamageSource.PROJECTILE,
		DamageableComponent.DamageSource.ABILITY, DamageableComponent.DamageSource.AREA,
	]
	var types := [&"", &"kinetic", &"energy", &"blast"]
	for i in kinds.size():
		_events.clear()
		var unit := _unit(5)
		_health(unit).apply_damage(5, ATTACKER, types[i], kinds[i])
		for event_name: StringName in [GameEvents.DAMAGE_ABSORBED, GameEvents.SHIELD_BROKEN]:
			var events := _named(event_name)
			assert_int(events.size()).is_equal(1)
			assert_that(events[0].payload["damage_type"]).is_equal(types[i])
			assert_int(events[0].payload["kind"]).is_equal(kinds[i])


func test_a_listener_reading_only_the_old_layer_keys_is_unaffected() -> void:
	var unit := _unit(10)
	var key := _shield(unit).get_layer_key()
	var seen: Array = []
	_channel.subscribe(func(event: GameEvent) -> void:
		if event.name == GameEvents.DAMAGE_ABSORBED:
			seen.append([event.payload["amount"], event.payload["layer"], event.payload["remaining"]])
		elif event.name == GameEvents.SHIELD_BROKEN:
			seen.append([event.payload["layer"]]))
	_health(unit).apply_damage(4, ATTACKER, &"energy", DamageableComponent.DamageSource.AREA)
	_health(unit).apply_damage(9)
	assert_array(seen).is_equal([[4, key, 6], [6, key, 0], [key]])
	for event: GameEvent in _events:
		assert_str(GameEvents.check_requirements(event)).is_empty()
