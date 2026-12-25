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


# --- #376: custom effect scenes ------------------------------------------------------------------

# A scene of one-shot particles: a GPU emitter on a child and a CPU emitter one level deeper, so the
# restart reaches every particle node below the root.
func _particle_scene(dim: int) -> PackedScene:
	var root := _node("Node%dD" % dim, "Boom")
	var gpu := _node("GPUParticles%dD" % dim, "Flash")
	var group := _node("Node%dD" % dim, "Group")
	var cpu := _node("CPUParticles%dD" % dim, "Embers")
	for p: Node in [gpu, cpu]:
		p.set(&"one_shot", true)
		p.set(&"emitting", false)
	root.add_child(gpu)
	root.add_child(group)
	group.add_child(cpu)
	for n: Node in [gpu, group, cpu]:
		n.owner = root
	var scene := PackedScene.new()
	assert_int(scene.pack(root)).is_equal(OK)
	root.free()
	return scene


# A scene whose root has play() and stop(): they count the calls, and the particle below is left alone.
func _scripted_scene(dim: int) -> PackedScene:
	var base := "Node3D" if dim == 3 else "Node2D"
	var script := GDScript.new()
	script.source_code = "extends %s\nvar plays := 0\nvar stops := 0\nfunc play() -> void:\n\tplays += 1\nfunc stop() -> void:\n\tstops += 1\n" % base
	assert_int(script.reload()).is_equal(OK)
	var root: Node = ClassDB.instantiate(base)
	root.set_script(script)
	var particles := _node("CPUParticles%dD" % dim, "Sparks")
	particles.set(&"emitting", false)
	root.add_child(particles)
	particles.owner = root
	var scene := PackedScene.new()
	assert_int(scene.pack(root)).is_equal(OK)
	root.free()
	return scene


# Property name -> scene, for every kind.
func _all(scene: PackedScene) -> Dictionary:
	var scenes := {}
	for property in [&"muzzle_scene", &"tracer_scene", &"impact_scene", &"destruction_scene", &"smoke_scene"]:
		scenes[property] = scene
	return scenes


func _node(type: String, node_name: String) -> Node:
	var node: Node = ClassDB.instantiate(type)
	node.name = node_name
	return node


func _set_scenes(presenter: Node, scenes: Dictionary) -> void:
	for property: StringName in scenes:
		presenter.set(property, scenes[property])


func _fx2d(bursts: int, smoke: int, scenes := {}, vision: VisionManager = null) -> CombatFx2D:
	var presenter := CombatFx2D.new()
	presenter.combat_channel = channel
	presenter.registry = registry
	presenter.max_bursts = bursts
	presenter.max_smoke = smoke
	presenter.vision = vision
	_set_scenes(presenter, scenes)
	add_child(presenter)
	return presenter


# The root of the custom scene in a slot: the only child of its holder.
func _root_of(presenter: Node, kind: int, index: int) -> Node:
	var offset := 0
	for k in kind:
		offset += (presenter.core as CombatFxCore).pool_size(k)
	return presenter.get_child(offset + index).get_child(0)


func _emitting(root: Node) -> Array:
	return CombatFxCore.particles_in(root).map(func(p: Node) -> bool: return p.get(&"emitting"))


func test_a_custom_scene_per_kind_fills_the_3d_pools_and_plays() -> void:
	fx = CombatFx3D.new()
	fx.registry = registry
	fx.max_bursts = 3
	fx.max_smoke = 2
	_set_scenes(fx, _all(_particle_scene(3)))
	add_child(fx)
	var slots := 3 * 4 + 2
	assert_int(fx.find_children("Boom", "Node3D", true, false).size()).is_equal(slots)
	assert_int(fx.find_children("*", "GPUParticles3D", true, false).size()).is_equal(slots)
	assert_int(fx.find_children("*", "CPUParticles3D", true, false).size()).is_equal(slots)
	assert_int(fx.find_children("*", "MeshInstance3D", true, false).size()).is_equal(0)  # no built-in tracer
	assert_int(fx.find_children("*", "OmniLight3D", true, false).size()).is_equal(0)  # its own look, no flash
	for kind in CombatFxCore.BURST_KINDS:
		var index := fx.core.play(kind, 0, Vector3(1, 0, 2), Vector3(5, 0, 2))
		var root := _root_of(fx, kind, index)
		assert_array(_emitting(root)).override_failure_message("%s did not restart" % Kind.keys()[kind]).is_equal([true, true])
		assert_bool((root.get_parent() as Node3D).visible).is_true()
	var smoker := _unit(1, Vector3(3, 0, 3))
	var smoke := fx.core.start_smoke(smoker.entity_id)
	assert_int(smoke).is_not_equal(-1)
	assert_array(_emitting(_root_of(fx, Kind.SMOKE, smoke))).is_equal([true, true])
	fx.core.advance(2.0)
	for kind in CombatFxCore.BURST_KINDS:
		assert_array(_emitting(_root_of(fx, kind, 0))).is_equal([false, false])
	assert_bool((_root_of(fx, Kind.TRACER, 0).get_parent() as Node3D).visible).is_false()
	fx.core.stop_smoke(smoker.entity_id)
	assert_array(_emitting(_root_of(fx, Kind.SMOKE, smoke))).is_equal([false, false])


func test_a_custom_scene_per_kind_fills_the_2d_pools_and_plays() -> void:
	var fx2d := _fx2d(3, 2, _all(_particle_scene(2)))
	var slots := 3 * 4 + 2
	assert_int(fx2d.get_child_count()).is_equal(slots)
	assert_int(fx2d.find_children("Boom", "Node2D", true, false).size()).is_equal(slots)
	assert_int(fx2d.find_children("*", "GPUParticles2D", true, false).size()).is_equal(slots)
	assert_int(fx2d.find_children("*", "Line2D", true, false).size()).is_equal(0)
	for kind in CombatFxCore.BURST_KINDS:
		var index := fx2d.core.play(kind, 0, Vector3(1, 0, 2), Vector3(5, 0, 2))
		assert_array(_emitting(_root_of(fx2d, kind, index))).is_equal([true, true])
	var smoker := _unit(1, Vector3(3, 0, 3))
	var smoke := fx2d.core.start_smoke(smoker.entity_id)
	assert_int(smoke).is_not_equal(-1)
	var holder := _root_of(fx2d, Kind.SMOKE, smoke).get_parent() as Node2D
	assert_vector(holder.position).is_equal(Vector2(3, 3))
	assert_array(_emitting(_root_of(fx2d, Kind.SMOKE, smoke))).is_equal([true, true])
	fx2d.core.advance(2.0)
	for kind in CombatFxCore.BURST_KINDS:
		assert_array(_emitting(_root_of(fx2d, kind, 0))).is_equal([false, false])
	fx2d.free()


func test_a_root_with_play_and_stop_is_driven_through_them() -> void:
	fx = CombatFx3D.new()
	fx.max_bursts = 2
	fx.impact_scene = _scripted_scene(3)
	add_child(fx)
	var fx2d := _fx2d(2, 1, {&"impact_scene": _scripted_scene(2)})
	for presenter: Node in [fx, fx2d]:
		var core: CombatFxCore = presenter.core
		var index := core.play(Kind.IMPACT, 0, Vector3.ONE)
		var root := _root_of(presenter, Kind.IMPACT, index)
		assert_int(root.get(&"plays")).is_equal(1)
		assert_array(_emitting(root)).is_equal([false])  # play() owns the scene; nothing else restarted
		core.advance(1.0)
		assert_int(root.get(&"stops")).is_equal(1)
		assert_int(_root_of(presenter, Kind.IMPACT, 1 - index).get(&"plays")).is_equal(0)
	fx2d.free()


func test_custom_scenes_are_built_with_the_pools_and_reused_when_full() -> void:
	fx = CombatFx3D.new()
	fx.combat_channel = channel
	fx.registry = registry
	fx.max_bursts = 4
	fx.max_smoke = 2
	_set_scenes(fx, _all(_particle_scene(3)))
	add_child(fx)
	var fx2d := _fx2d(4, 2, _all(_particle_scene(2)))
	var shooter := _unit(0, Vector3.ZERO)
	var targets: Array[Unit] = []
	for i in 6:
		targets.append(_unit(1, Vector3(i * 2.0, 0, 5), 10000))
	var roots_3d := fx.find_children("Boom", "Node3D", true, false)
	var roots_2d := fx2d.find_children("Boom", "Node2D", true, false)
	var nodes_3d := _descendants(fx)
	var nodes_2d := _descendants(fx2d)
	var objects := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	for i in 300:
		var target := targets[i % targets.size()]
		fx.on_attack(shooter.entity_id, target.entity_id, true)
		fx2d.on_attack(shooter.entity_id, target.entity_id, true)
		_health(target).apply_damage(1, shooter.entity_id)
		channel.emit(GameEvent.create(GameEvents.ENTITY_DESTROYED, target.entity_id))
		fx.core.start_smoke(target.entity_id)
		fx2d.core.start_smoke(target.entity_id)
		fx.core.advance(0.01)
		fx2d.core.advance(0.01)
	assert_float(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)).is_equal(objects)
	assert_int(_descendants(fx)).is_equal(nodes_3d)
	assert_int(_descendants(fx2d)).is_equal(nodes_2d)
	assert_array(fx.find_children("Boom", "Node3D", true, false)).is_equal(roots_3d)
	assert_array(fx2d.find_children("Boom", "Node2D", true, false)).is_equal(roots_2d)
	for presenter: Node in [fx, fx2d]:
		var core: CombatFxCore = presenter.core
		assert_int(core.active_count(Kind.IMPACT)).is_equal(4)  # full, so the oldest was reused
		var first := core.play(Kind.DESTRUCTION, 1, Vector3.ZERO)
		for i in 3:
			core.play(Kind.DESTRUCTION, 1, Vector3.ONE)
		assert_int(core.play(Kind.DESTRUCTION, 1, Vector3.ONE)).is_equal(first)
	fx2d.free()


func test_fog_hides_custom_scenes() -> void:
	var manager: VisionManager = load(MANAGER_SCENE).instantiate()
	manager.fog_size = Vector2i(40, 40)
	add_child(manager)
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 100, 3)
	var seen := _unit(1, Vector3(6.5, 0, 5.5))
	var fogged := _unit(1, Vector3(30.5, 0, 30.5))
	manager.step_backend()
	fx = CombatFx3D.new()
	fx.combat_channel = channel
	fx.registry = registry
	fx.vision = manager
	fx.impact_scene = _particle_scene(3)
	add_child(fx)
	var fx2d := _fx2d(48, 16, {&"impact_scene": _particle_scene(2)}, manager)

	_health(seen).apply_damage(5)
	for presenter: Node in [fx, fx2d]:
		var slot: int = presenter.core.last_played(Kind.IMPACT)
		assert_bool(_root_of(presenter, Kind.IMPACT, slot).get_parent().get(&"visible")).is_true()
	_health(fogged).apply_damage(5)
	var hidden := {}
	for presenter: Node in [fx, fx2d]:
		var slot: int = presenter.core.last_played(Kind.IMPACT)
		hidden[presenter] = slot
		assert_bool(presenter.core.is_shown(Kind.IMPACT, slot)).is_false()
		assert_bool(_root_of(presenter, Kind.IMPACT, slot).get_parent().get(&"visible")).is_false()
	viewer.position = Vector3(29.5, 0, 30.5)
	manager.step_backend()
	for presenter: Node in [fx, fx2d]:
		assert_bool(_root_of(presenter, Kind.IMPACT, hidden[presenter]).get_parent().get(&"visible")).is_true()
	fx2d.free()
	manager.free()


func test_durations_keep_a_longer_custom_scene_busy() -> void:
	fx = CombatFx3D.new()
	fx.destruction_scene = _particle_scene(3)
	fx.durations[Kind.DESTRUCTION] = 3.0
	add_child(fx)
	var index := fx.core.play(Kind.DESTRUCTION, 0, Vector3.ZERO)
	fx.core.play(Kind.IMPACT, 0, Vector3.ZERO)
	fx.core.advance(2.0)
	assert_bool(fx.core.is_active(Kind.DESTRUCTION, index)).is_true()
	assert_array(_emitting(_root_of(fx, Kind.DESTRUCTION, index))).is_equal([true, true])
	assert_int(fx.core.active_count(Kind.IMPACT)).is_equal(0)  # the other kinds keep their defaults
	fx.core.advance(1.5)
	assert_bool(fx.core.is_active(Kind.DESTRUCTION, index)).is_false()
	assert_array(_emitting(_root_of(fx, Kind.DESTRUCTION, index))).is_equal([false, false])


func test_effect_scale_sizes_3d_effects() -> void:
	fx = CombatFx3D.new()
	fx.max_bursts = 2
	fx.max_smoke = 1
	fx.effect_scale = 2.0
	fx.impact_scene = _particle_scene(3)
	fx.tracer_scene = _particle_scene(3)
	add_child(fx)
	var impact_holder := _root_of(fx, Kind.IMPACT, 0).get_parent() as Node3D
	assert_vector(impact_holder.scale).is_equal_approx(Vector3(2, 2, 2), Vector3.ONE * 0.0001)
	var muzzle := fx.get_child(0).get_child(0) as CPUParticles3D
	assert_float(muzzle.scale_amount_max).is_equal_approx(0.5, 0.0001)  # built-in 0.25 per unit
	assert_float(muzzle.initial_velocity_max).is_equal_approx(4.0, 0.0001)
	var light := fx.find_children("*", "OmniLight3D", true, false)[0] as OmniLight3D
	assert_float(light.omni_range).is_equal_approx(12.0, 0.0001)
	# A tracer scene spans its two ends: centred between them, stretched to the distance, effect_scale wide.
	fx.core.play(Kind.TRACER, 0, Vector3(0, 1, 0), Vector3(4, 1, 0))
	var tracer := _root_of(fx, Kind.TRACER, 0).get_parent() as Node3D
	assert_vector(tracer.position).is_equal_approx(Vector3(2, 1, 0), Vector3.ONE * 0.0001)
	assert_vector(tracer.basis.get_scale()).is_equal_approx(Vector3(2, 2, 4), Vector3.ONE * 0.0001)
	assert_vector(tracer.basis.z.normalized().abs()).is_equal_approx(Vector3(1, 0, 0), Vector3.ONE * 0.0001)


func test_defaults_keep_the_built_in_look() -> void:
	_fx3d(2, 1)
	var fx2d := _fx2d(2, 1)
	for presenter: Node in [fx, fx2d]:
		for kind in Kind.size():
			assert_object(presenter.scene_of(kind)).is_null()
		assert_array(presenter.core.durations).is_equal(CombatFxCore.DURATIONS)
	assert_float(fx.effect_scale).is_equal(1.0)
	assert_int(fx.find_children("*", "CPUParticles3D", true, false).size()).is_equal(2 * 3 + 1)
	assert_int(fx.find_children("*", "MeshInstance3D", true, false).size()).is_equal(2)
	assert_int(fx.find_children("*", "OmniLight3D", true, false).size()).is_equal(2)
	assert_float((fx.get_child(0).get_child(0) as CPUParticles3D).scale_amount_max).is_equal(0.25)
	assert_int(fx2d.find_children("*", "CPUParticles2D", true, false).size()).is_equal(2 * 3 + 1)
	assert_int(fx2d.find_children("*", "Line2D", true, false).size()).is_equal(2)
	fx2d.free()


func test_a_root_of_the_wrong_dimension_keeps_the_built_in_look() -> void:
	fx = CombatFx3D.new()
	fx.max_bursts = 2
	fx.max_smoke = 1
	fx.impact_scene = _particle_scene(2)  # a Node2D root
	add_child(fx)
	assert_int(fx.find_children("Boom", "", true, false).size()).is_equal(0)
	assert_int(fx.find_children("*", "CPUParticles3D", true, false).size()).is_equal(2 * 3 + 1)
	var index := fx.core.play(Kind.IMPACT, 0, Vector3.ONE)
	assert_bool((fx.get_child(2 * 2 + index).get_child(0) as CPUParticles3D).emitting).is_true()
