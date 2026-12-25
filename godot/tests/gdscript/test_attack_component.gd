extends GdUnitTestSuite
## M6-02: AttackComponent / MeleeAttackComponent delegate to the C# attack rules (C-16).

var attacker: UnitEntity
var melee: MeleeAttackComponent
var victim: UnitEntity
var victim_health: DamageableComponent
var channel: EventChannel
var events: Array[GameEvent] = []
var failures: Array[String] = []
var landed: Array[int] = []


func _make_unit(team: int, pos: Vector3) -> UnitEntity:
	var unit := UnitEntity.new()
	unit.team = team
	var components := Node.new()
	components.name = "Components"
	unit.add_child(components)
	unit.position = pos
	return unit


func _add(unit: UnitEntity, component: Node) -> Node:
	unit.get_node("Components").add_child(component)
	component.owner = unit
	return component


func before_test() -> void:
	events.clear()
	failures.clear()
	landed.clear()
	attacker = _make_unit(0, Vector3.ZERO)
	melee = MeleeAttackComponent.new()
	melee.attack_range = 5.0
	melee.damage = 4
	melee.cooldown = 1.0
	channel = EventChannel.new()
	channel.warn_without_listeners = false
	channel.subscribe(func(event: GameEvent) -> void: events.append(event))
	melee.event_channel = channel
	melee.attack_failed.connect(func(reason: String) -> void: failures.append(reason))
	melee.applied_damage.connect(func(amount: int) -> void: landed.append(amount))
	_add(attacker, melee)
	add_child(attacker)
	victim = _make_unit(1, Vector3(3, 0, 4))  # exactly 5 away on the (x, z) plane
	victim_health = DamageableComponent.new()
	victim_health.max_health = 10
	_add(victim, victim_health)
	add_child(victim)


func after_test() -> void:
	attacker.free()
	if is_instance_valid(victim):
		victim.free()


func test_in_range_attack_damages_once_per_cooldown() -> void:
	assert_int(melee.attack(victim)).is_equal(4)
	assert_int(melee.attack(victim)).is_equal(0)
	assert_array(failures).is_equal(["on_cooldown"])
	melee.tick(1.0)
	assert_int(melee.attack(victim)).is_equal(4)
	assert_int(victim_health.current_health).is_equal(2)
	assert_array(landed).is_equal([4, 4])


func test_range_boundary_is_inclusive() -> void:
	assert_bool(melee.target_in_range(victim)).is_true()  # the old owner.distance_squared_to call failed here
	victim.position = Vector3(3, 0, 4.01)
	assert_bool(melee.target_in_range(victim)).is_false()


func test_out_of_range_reports_reason_and_order_failed() -> void:
	victim.position = Vector3(30, 0, 0)
	assert_int(melee.attack(victim)).is_equal(0)
	assert_array(failures).is_equal(["out_of_range"])
	assert_int(victim_health.current_health).is_equal(10)
	assert_int(events.size()).is_equal(1)
	assert_str(events[0].name).is_equal(GameEvents.ORDER_FAILED)
	assert_str(events[0].payload["reason"]).is_equal("out_of_range")


func test_friendly_and_dead_targets_are_rejected() -> void:
	victim.team = 0
	assert_str(melee.check_target(victim)).is_equal("target_friendly")
	victim.team = 1
	victim_health.apply_damage(100)
	assert_str(melee.check_target(victim)).is_equal("target_dead")
	assert_str(melee.check_target(null)).is_equal("no_target")


func test_shared_attack_target_sees_target_move_and_die() -> void:
	var shared := AttackTarget.new()
	shared.target = victim
	var projectile_a := shared  # a second holder is the same reference, not a copy
	victim.position = Vector3(1, 0, 1)
	assert_vector(projectile_a.get_target_position()).is_equal(Vector3(1, 0, 1))
	assert_str(melee.check_attack_target(shared)).is_equal("")
	if is_instance_valid(victim):
		victim.free()
	victim = null
	assert_bool(projectile_a.has_target()).is_false()
	assert_str(melee.check_attack_target(shared)).is_equal("no_target")


func _air_profile() -> NavigationProfile:
	var profile := NavigationProfile.new()
	profile.domain = &"air"
	return profile


func test_target_layer_defaults_from_the_navigation_domain() -> void:
	assert_int(TargetLayers.of(victim)).is_equal(TargetLayers.GROUND)
	victim.navigation_profile = _air_profile()
	assert_int(TargetLayers.of(victim)).is_equal(TargetLayers.AIR)
	assert_int(TargetLayers.from_domain(&"water")).is_equal(TargetLayers.WATER)
	assert_int(TargetLayers.from_domain(&"ground")).is_equal(TargetLayers.GROUND)
	assert_int(TargetLayers.from_domain(&"tunnels")).is_equal(TargetLayers.GROUND)
	var building: BuildingEntity = auto_free(BuildingEntity.new())
	assert_int(TargetLayers.of(building)).is_equal(TargetLayers.STRUCTURE)
	assert_int(TargetLayers.of(null)).is_equal(TargetLayers.GROUND)


func test_default_mask_engages_every_layer() -> void:
	assert_int(melee.target_layers).is_equal(TargetLayers.ALL)
	victim.navigation_profile = _air_profile()
	assert_str(melee.check_target(victim)).is_equal("")


func test_ground_weapon_cannot_engage_air_target() -> void:
	melee.target_layers = TargetLayers.MASK_GROUND | TargetLayers.MASK_WATER
	victim.navigation_profile = _air_profile()
	victim.position = Vector3(30, 0, 0)  # also out of range: the layer is reported first
	assert_int(melee.attack(victim)).is_equal(0)
	assert_array(failures).is_equal(["target_layer"])
	assert_int(victim_health.current_health).is_equal(10)
	assert_int(events.size()).is_equal(1)
	assert_str(events[0].payload["reason"]).is_equal("target_layer")
	assert_float(melee.get_cooldown_remaining()).is_equal(0.0)
	melee.target_layers = TargetLayers.MASK_AIR
	victim.position = Vector3(3, 0, 4)
	assert_int(melee.attack(victim)).is_equal(4)


func test_projectile_launch_uses_the_target_layer_check() -> void:
	var ranged := ProjectileAttackComponent.new()
	ranged.attack_range = 50.0
	ranged.target_layers = TargetLayers.MASK_GROUND
	ranged.projectile = ProjectileData.new()
	var reasons: Array[String] = []
	ranged.attack_failed.connect(func(reason: String) -> void: reasons.append(reason))
	_add(attacker, ranged)
	victim.navigation_profile = _air_profile()
	var target := AttackTarget.new()
	target.target = victim
	var simulation := ProjectileSimulationBridge.new()
	assert_bool(ranged.launch(simulation, victim.entity_id, target)).is_false()
	assert_array(reasons).is_equal(["target_layer"])


## #351: a direct-fire projectile weapon is refused at launch by a wall between it and the target, and
## passes the check once the wall is gone; the refused launch does not start the cooldown.
func test_projectile_launch_checks_line_of_fire() -> void:
	var ranged := ProjectileAttackComponent.new()
	ranged.attack_range = 50.0
	ranged.requires_line_of_fire = true
	ranged.projectile = ProjectileData.new()
	var reasons: Array[String] = []
	ranged.attack_failed.connect(func(reason: String) -> void: reasons.append(reason))
	_add(attacker, ranged)
	var walls := LineOfFireBridge.new()
	walls.configure(10, 10, Vector2.ZERO, 1.0)
	walls.set_occluder(2, 2, 2.0)  # between (0, 0) and the victim at (3, 4) on the (x, z) plane
	walls.commit()
	ranged.line_of_fire_geometry = walls
	var target := AttackTarget.new()
	target.target = victim
	var simulation := ProjectileSimulationBridge.new()
	assert_bool(ranged.launch(simulation, victim.entity_id, target)).is_false()
	assert_float(ranged.get_cooldown_remaining()).is_equal(0.0)
	walls.clear_occluder(2, 2)
	walls.commit()
	assert_str(ranged.check_attack_target(target)).is_empty()
	assert_array(reasons).is_equal(["line_of_fire_blocked"])


## #385: a damage or range change between two shots keeps the running cooldown.
func test_changing_damage_or_range_keeps_the_running_cooldown() -> void:
	assert_int(melee.attack(victim)).is_equal(4)
	melee.tick(0.25)
	melee.damage = 5
	melee.attack_range = 6.0
	assert_float(melee.get_cooldown_remaining()).is_equal_approx(0.75, 0.0001)
	assert_int(melee.attack(victim)).is_equal(0)
	assert_array(failures).is_equal(["on_cooldown"])
	melee.tick(0.75)
	assert_int(melee.attack(victim)).is_equal(5)


## #385: a changed cooldown keeps the progress (remaining scaled by new / old); 0 makes the unit ready.
func test_changing_the_cooldown_scales_the_remaining_time() -> void:
	assert_int(melee.attack(victim)).is_equal(4)
	melee.tick(0.5)
	melee.cooldown = 2.0
	assert_float(melee.get_cooldown_remaining()).is_equal_approx(1.0, 0.0001)
	melee.cooldown = 0.0
	assert_float(melee.get_cooldown_remaining()).is_equal(0.0)
	assert_int(melee.attack(victim)).is_equal(4)


## #385: a ready unit stays ready after a change; reset_cooldown ends a running cooldown on purpose.
func test_change_while_ready_and_reset_cooldown() -> void:
	melee.cooldown = 3.0
	melee.damage = 2
	assert_float(melee.get_cooldown_remaining()).is_equal(0.0)
	assert_int(melee.attack(victim)).is_equal(2)
	assert_float(melee.get_cooldown_remaining()).is_equal(3.0)
	melee.reset_cooldown()
	assert_float(melee.get_cooldown_remaining()).is_equal(0.0)
	assert_int(melee.attack(victim)).is_equal(2)
