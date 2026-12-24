extends GdUnitTestSuite
## #314: CombatFx2D / CombatFx3D play pooled, fog-aware combat effects from combat events and never
## touch health or the simulation.

const MANAGER_SCENE := "res://addons/cohors/features/vision/vision_manager.tscn"
const Kind := CombatFxCore.Kind

class Unit extends BaseEntity:
	pass

var registry: EntityRegistry
var channel: EventChannel
var fx: CombatFx3D


func before_test() -> void:
	registry = EntityRegistry.new()
	add_child(registry)
	channel = EventChannel.new()
	channel.domain = &"combat"
	channel.warn_without_listeners = false


func after_test() -> void:
	if is_instance_valid(fx):
		fx.free()
	registry.free()


func _fx3d(bursts := 48, smoke := 16, vision: VisionManager = null) -> CombatFx3D:
	fx = CombatFx3D.new()
	fx.combat_channel = channel
	fx.registry = registry
	fx.max_bursts = bursts
	fx.max_smoke = smoke
	fx.vision = vision
	add_child(fx)
	return fx


# A BaseEntity with a DamageableComponent on the combat channel, registered in the test registry.
func _unit(team: int, at: Vector3, max_health := 100, sight := 0) -> Unit:
	var unit := Unit.new()
	unit.team = team
	unit.sight_range = sight
	unit.position = at
	var components := Node.new()
	components.name = "Components"
	unit.add_child(components)
	var health := DamageableComponent.new()
	health.max_health = max_health
	health.event_channel = channel
	components.add_child(health)
	health.owner = unit
	add_child(unit)
	return unit


func _health(unit: Node) -> DamageableComponent:
	return BaseComponent.find_on(unit, DamageableComponent) as DamageableComponent


func _descendants(node: Node) -> int:
	return node.find_children("*", "", true, false).size()


func test_pools_never_grow_past_the_cap_after_500_events() -> void:
	_fx3d(8, 4)
	var shooter := _unit(0, Vector3(0, 0, 0))
	var targets: Array[Unit] = []
	for i in 10:
		targets.append(_unit(1, Vector3(i * 2.0, 0, 5), 10000))
	var nodes_before := _descendants(fx)
	for i in 500:
		var target := targets[i % targets.size()]
		fx.on_attack(shooter.entity_id, target.entity_id, true)
		_health(target).apply_damage(1 + i % 3, shooter.entity_id)
		channel.emit(GameEvent.create(GameEvents.ENTITY_DESTROYED, target.entity_id))
		fx.core.start_smoke(target.entity_id)
		fx.core.advance(0.01)
	assert_int(_descendants(fx)).is_equal(nodes_before)
	for kind in CombatFxCore.BURST_KINDS:
		assert_int(fx.core.pool_size(kind)).is_equal(8)
		assert_int(fx.core.active_count(kind)).is_less_equal(8)
	assert_int(fx.core.active_count(Kind.IMPACT)).is_equal(8)  # full, so the oldest was reused
	assert_int(fx.core.active_count(Kind.SMOKE)).is_less_equal(4)
	assert_int(fx.find_children("*", "CPUParticles3D", true, false).size()).is_equal(8 * 3 + 4)
	assert_int(fx.find_children("*", "OmniLight3D", true, false).size()).is_equal(8)


func test_a_full_pool_reuses_the_oldest_slot() -> void:
	_fx3d(3, 1)
	var first := fx.core.play(Kind.IMPACT, 1, Vector3.ZERO)
	var second := fx.core.play(Kind.IMPACT, 1, Vector3.ONE)
	fx.core.play(Kind.IMPACT, 1, Vector3.ONE)
	assert_int(fx.core.play(Kind.IMPACT, 1, Vector3.ONE)).is_equal(first)
	assert_int(fx.core.play(Kind.IMPACT, 1, Vector3.ONE)).is_equal(second)


func test_effects_in_fog_play_hidden_and_visible_ones_show() -> void:
	var manager: VisionManager = load(MANAGER_SCENE).instantiate()
	manager.fog_size = Vector2i(40, 40)
	add_child(manager)
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 100, 3)
	var seen := _unit(1, Vector3(6.5, 0, 5.5))
	var fogged := _unit(1, Vector3(30.5, 0, 30.5))
	var own_in_fog := _unit(0, Vector3(30.5, 0, 20.5))
	manager.step_backend()
	assert_bool(manager.get_vision_grid().is_visible(0, Vector2i(30, 30))).is_false()
	_fx3d(48, 16, manager)

	_health(seen).apply_damage(5)
	var visible_slot := fx.core.last_played(Kind.IMPACT)
	assert_bool(fx.core.is_shown(Kind.IMPACT, visible_slot)).is_true()
	_health(fogged).apply_damage(5)
	var hidden_slot := fx.core.last_played(Kind.IMPACT)
	assert_bool(fx.core.is_shown(Kind.IMPACT, hidden_slot)).is_false()
	assert_bool((fx.get_child(fx.core.pool_size(Kind.MUZZLE) * 2 + hidden_slot) as Node3D).visible).is_false()
	# The local team's own effects always show, fog or not.
	_health(own_in_fog).apply_damage(5)
	assert_bool(fx.core.is_shown(Kind.IMPACT, fx.core.last_played(Kind.IMPACT))).is_true()

	# A vision change re-checks live effects: the fogged impact shows once its cell is seen.
	viewer.position = Vector3(29.5, 0, 30.5)
	manager.step_backend()
	assert_bool(fx.core.is_shown(Kind.IMPACT, hidden_slot)).is_true()
	assert_bool(fx.core.is_shown(Kind.IMPACT, visible_slot)).is_false()
	manager.free()


func test_smoke_starts_below_the_threshold_and_stops_at_full_health() -> void:
	_fx3d()
	var unit := _unit(1, Vector3(2, 0, 2))
	var health := _health(unit)
	health.apply_damage(60)  # 40% left: above 35%
	assert_int(fx.core.smoke_slot_of(unit.entity_id)).is_equal(-1)
	health.apply_damage(10)  # 30%
	var slot := fx.core.smoke_slot_of(unit.entity_id)
	assert_int(slot).is_not_equal(-1)
	assert_bool(fx.core.is_active(Kind.SMOKE, slot)).is_true()
	assert_bool(fx.find_children("*", "CPUParticles3D", true, false).filter(
		func(p: CPUParticles3D) -> bool: return not p.one_shot and p.emitting).size() == 1).is_true()
	health.repair(100)
	fx.core.advance(0.016)
	assert_int(fx.core.smoke_slot_of(unit.entity_id)).is_equal(-1)
	assert_int(fx.core.active_count(Kind.SMOKE)).is_equal(0)


func test_no_smoke_pool_plays_no_smoke() -> void:
	_fx3d(4, 0)
	var unit := _unit(1, Vector3.ZERO)
	_health(unit).apply_damage(90)
	assert_int(fx.core.smoke_slot_of(unit.entity_id)).is_equal(-1)
	assert_int(fx.core.active_count(Kind.IMPACT)).is_equal(1)


func test_smoke_stops_on_despawn_and_destruction() -> void:
	_fx3d()
	var leaving := _unit(1, Vector3(2, 0, 2))
	var dying := _unit(1, Vector3(4, 0, 2))
	_health(leaving).apply_damage(80)
	_health(dying).apply_damage(80)
	assert_int(fx.core.active_count(Kind.SMOKE)).is_equal(2)
	var leaving_id := leaving.entity_id
	leaving.free()
	fx.core.advance(0.016)
	assert_int(fx.core.smoke_slot_of(leaving_id)).is_equal(-1)
	_health(dying).apply_damage(80)
	assert_int(fx.core.smoke_slot_of(dying.entity_id)).is_equal(-1)
	assert_int(fx.core.active_count(Kind.SMOKE)).is_equal(0)
	assert_int(fx.core.active_count(Kind.DESTRUCTION)).is_equal(1)


func test_effects_are_presentation_only() -> void:
	_fx3d()
	var shooter := _unit(0, Vector3.ZERO)
	var target := _unit(1, Vector3(3, 0, 0))
	for i in 20:
		fx.on_attack(shooter.entity_id, target.entity_id, true)
		fx.core.advance(0.1)
	fx.core.advance(1.0)
	assert_int(_health(target).current_health).is_equal(100)
	assert_int(_health(shooter).current_health).is_equal(100)
	assert_int(fx.core.active_count(Kind.MUZZLE)).is_equal(0)  # expired


func test_watch_plays_muzzle_and_tracer_for_hitscan_attacks() -> void:
	_fx3d()
	var shooter := _unit(0, Vector3.ZERO)
	var attack := AttackComponent.new()
	attack.attack_range = 10.0
	shooter.get_node("Components").add_child(attack)
	attack.owner = shooter
	var target := _unit(1, Vector3(3, 0, 0))
	fx.watch(attack)
	assert_int(attack.try_attack(target)).is_equal(10)
	assert_int(fx.core.active_count(Kind.MUZZLE)).is_equal(1)
	assert_int(fx.core.active_count(Kind.TRACER)).is_equal(1)
	assert_int(fx.core.active_count(Kind.IMPACT)).is_equal(1)
	fx.free()
	assert_int(attack.get_signal_connection_list(&"attack_performed").size()).is_equal(0)


func test_2d_presenter_shares_the_pools_and_unsubscribes_on_exit() -> void:
	var fx2d := CombatFx2D.new()
	fx2d.combat_channel = channel
	fx2d.registry = registry
	fx2d.max_bursts = 4
	fx2d.max_smoke = 2
	add_child(fx2d)
	var unit := _unit(1, Vector3.ZERO)
	var before := _descendants(fx2d)
	assert_int(before).is_equal(4 * 4 + 2)
	for i in 50:
		_health(unit).apply_damage(1)
	assert_int(_descendants(fx2d)).is_equal(before)
	assert_int(fx2d.core.active_count(Kind.IMPACT)).is_equal(4)
	assert_bool(channel.is_subscribed(fx2d.core.on_event)).is_true()
	var core := fx2d.core
	fx2d.free()
	assert_bool(channel.is_subscribed(core.on_event)).is_false()


# #330: every particle emitter draws the one soft round texture its presenter built with its pools, and
# every colour ramp fades to transparent.
func test_emitters_share_one_soft_round_texture_and_fade_out() -> void:
	_fx3d(3, 2)
	var emitters := fx.find_children("*", "CPUParticles3D", true, false)
	assert_int(emitters.size()).is_equal(3 * 3 + 2)
	var disc := ((emitters[0] as CPUParticles3D).mesh.material as StandardMaterial3D).albedo_texture
	assert_object(disc).is_instanceof(GradientTexture2D)
	assert_int((disc as GradientTexture2D).fill).is_equal(GradientTexture2D.FILL_RADIAL)
	var falloff := (disc as GradientTexture2D).gradient
	assert_float(falloff.sample(0.0).a).is_equal(1.0)
	assert_float(falloff.sample(1.0).a).is_equal(0.0)
	for p: CPUParticles3D in emitters:
		var material := p.mesh.material as StandardMaterial3D
		assert_object(material.albedo_texture).is_same(disc)
		assert_int(material.transparency).is_equal(BaseMaterial3D.TRANSPARENCY_ALPHA)
		assert_int(material.billboard_mode).is_equal(BaseMaterial3D.BILLBOARD_PARTICLES)
		assert_bool(material.billboard_keep_scale).override_failure_message("particles are drawn at mesh size, not at their own scale").is_true()
		assert_float(p.color_ramp.sample(1.0).a).is_equal(0.0)

	var fx2d := CombatFx2D.new()
	fx2d.max_bursts = 3
	fx2d.max_smoke = 2
	add_child(fx2d)
	var emitters_2d := fx2d.find_children("*", "CPUParticles2D", true, false)
	assert_int(emitters_2d.size()).is_equal(3 * 3 + 2)
	var disc_2d := (emitters_2d[0] as CPUParticles2D).texture
	assert_object(disc_2d).is_instanceof(GradientTexture2D)
	for p: CPUParticles2D in emitters_2d:
		assert_object(p.texture).is_same(disc_2d)
		assert_float(p.color_ramp.sample(1.0).a).is_equal(0.0)
	fx2d.free()
