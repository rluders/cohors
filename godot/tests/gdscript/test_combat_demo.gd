extends GdUnitTestSuite
## M6-08: the combat and squads demo plays its scripted scenario to the end, headless, in 2D and 3D:
## two squads form up and attack through SquadBridge orders, melee, projectile, ability and area (#341)
## damage all land, the ability respects its cooldown, and the target is destroyed. The match rules (#345) end the
## match with a victory when the red headquarters falls and a defeat when every blue unit does.

const SCENES := {2: "res://demo/combat/combat_2d.tscn", 3: "res://demo/combat/combat_3d.tscn"}
const MAX_STEPS := 1800


func _boot(dimension: int, marks := true) -> Node:
	var scene: Node = (load(SCENES[dimension]) as PackedScene).instantiate()
	scene.autoplay = false
	scene.marks = marks
	add_child(scene)
	return auto_free(scene)


func test_scenario_completes(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	var completed := [0]
	demo.scenario_completed.connect(func() -> void: completed[0] += 1)
	# The formation order went to each squad, not to each unit.
	assert_array(demo.squad_orders).contains_exactly(["1 move %d" % demo.ALPHA_SIZE, "2 move %d" % demo.BRAVO_SIZE])
	var steps := 0
	while demo.phase == demo.Phase.FORMING and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_int(demo.phase).override_failure_message("the squads never formed up").is_equal(demo.Phase.ATTACKING)
	assert_array(demo.squad_orders.slice(2)).contains_exactly(["1 attack %d" % demo.ALPHA_SIZE, "2 attack %d" % demo.BRAVO_SIZE])
	while demo.phase != demo.Phase.DONE and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_int(demo.phase).override_failure_message("the target survived %d steps" % steps).is_equal(demo.Phase.DONE)
	assert_int(completed[0]).is_equal(1)
	assert_bool(demo.is_alive(demo.target_id)).is_false()
	assert_int(demo.health_of(demo.target_id)).is_equal(0)
	# #345: the headquarters fell, so red is defeated and blue wins in the same step.
	assert_bool(demo.match_rules.is_ended()).is_true()
	assert_bool(demo.match_rules.is_defeated(demo.RED)).is_true()
	assert_bool(demo.match_rules.is_defeated(demo.BLUE)).is_false()
	assert_array(Array(demo.match_rules.get_winners())).contains_exactly([demo.BLUE])
	assert_str(demo.match_text).is_equal("VICTORY")
	var ended: Array = demo.match_events.filter(func(e: Dictionary) -> bool: return e["type"] == "match_ended")
	assert_int(ended.size()).is_equal(1)
	assert_int(ended[0]["tick"]).is_equal(demo.ticks)
	# Every damage path landed, through DamageableComponent, and E-04 says so.
	for kind in ["melee", "projectile", "ability", "area"]:
		assert_int(demo.damage_by_kind[kind]).override_failure_message("no %s damage" % kind).is_greater(0)
	# #341: the shell's blast reached the target and both guards beside it, and never a blue unit.
	var splashed: Array = demo.area_damage_by_target.keys()
	assert_int(splashed.filter(func(id: int) -> bool: return demo.units[id].team == demo.RED).size()).is_equal(3)
	assert_array(splashed.filter(func(id: int) -> bool: return demo.units[id].team == demo.BLUE)).is_empty()
	assert_array(demo.log_combat).contains([GameEvents.DAMAGE_APPLIED, GameEvents.ENTITY_DESTROYED])
	# #378: the target's shield absorbed hits and broke before its health went.
	assert_int(demo.shield_absorbed).is_greater_equal(demo.SHIELD_MAX)
	assert_int(demo.shield_breaks).is_greater(0)
	# The guards hit back: damage was taken on both sides.
	var blue_hurt := false
	for unit: Node in demo.units.values():
		blue_hurt = blue_hurt or (unit.team == demo.BLUE and unit.health.current_health < unit.health.max_health)
	assert_bool(blue_hurt).override_failure_message("the guards never hurt a blue unit").is_true()
	assert_array(demo.log_orders).contains([GameEvents.ORDER_ISSUED])
	# The combat effects (#314) played every kind the scenario triggers.
	for kind in [CombatFxCore.Kind.MUZZLE, CombatFxCore.Kind.TRACER, CombatFxCore.Kind.IMPACT, CombatFxCore.Kind.DESTRUCTION]:
		assert_int(demo.fx.core.last_played(kind)).override_failure_message("no %s effect" % CombatFxCore.Kind.keys()[kind]).is_not_equal(-1)
	# #376: the destruction burst is the demo's own scene, one instance per slot, built with the pools.
	var bursts: Array[Node] = demo.fx.find_children("Destruction", "Node", true, false)
	assert_int(bursts.size()).is_equal(demo.fx.core.pool_size(CombatFxCore.Kind.DESTRUCTION))
	assert_float(demo.fx.core.durations[CombatFxCore.Kind.DESTRUCTION]).is_equal(demo.DESTRUCTION_SECONDS)
	# #377: the destroyed target left its debris and its crater.
	assert_int(demo.battlefield.core.last_played(BattlefieldMarksCore.Kind.DEBRIS)).is_not_equal(-1)
	assert_int(demo.battlefield.core.last_played(BattlefieldMarksCore.Kind.MARK)).is_not_equal(-1)
	# The ability was refused while cooling down, and accepted uses are at least a cooldown apart.
	assert_int(demo.bolt_ticks.size()).is_greater(1)
	assert_int(demo.bolt_refusals.get("on_cooldown", 0)).is_greater(0)
	var min_gap := int(ceil(demo.BOLT_COOLDOWN / demo.STEP)) - 1
	for i in range(1, demo.bolt_ticks.size()):
		assert_int(demo.bolt_ticks[i] - demo.bolt_ticks[i - 1]).is_greater_equal(min_gap)
	# Fallen members left their squads: each squad lists only live units.
	for squad: SquadBridge in [demo.alpha, demo.bravo]:
		for id in squad.get_members():
			assert_bool(demo.is_alive(id)).is_true()


# #377: the battlefield marks are presentation only. The scenario plays out the same, tick for tick, with them
# on and off.
func test_battlefield_marks_change_no_simulation_result(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var results := []
	for marks in [true, false]:
		var demo := _boot(dimension, marks)
		assert_bool(demo.battlefield != null).is_equal(marks)
		var steps := 0
		while demo.phase != demo.Phase.DONE and steps < MAX_STEPS:
			demo.step()
			steps += 1
		var units := {}
		for id: int in demo.units:
			var unit: Node = demo.units[id]
			units[id] = [unit.pos, unit.health.current_health, unit.is_alive()]
		results.append({"ticks": demo.ticks, "units": units, "damage": demo.damage_by_kind.duplicate(),
			"area": demo.area_damage_by_target.duplicate(), "bolts": demo.bolt_ticks.duplicate(),
			"combat": demo.log_combat.duplicate(), "match": demo.match_events.duplicate(true)})
	assert_int(results[0]["ticks"]).is_greater(0)
	assert_dict(results[0]).is_equal(results[1])


func test_losing_every_blue_unit_is_a_defeat(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	# #345: blue loses by elimination; red's guards and headquarters still stand.
	var demo := _boot(dimension)
	var blue: Array = demo.units.values().filter(func(u: Node) -> bool: return u.team == demo.BLUE)
	for unit: Node in blue.slice(1):
		unit.health.apply_damage(unit.health.max_health)
	demo.step()
	assert_bool(demo.match_rules.is_ended()).is_false()
	assert_str(demo.match_text).is_empty()
	assert_int(demo.match_rules.get_alive(demo.BLUE)).is_equal(1)
	blue[0].health.apply_damage(blue[0].health.max_health)
	demo.step()
	assert_bool(demo.match_rules.is_defeated(demo.BLUE)).is_true()
	assert_bool(demo.match_rules.is_defeated(demo.RED)).is_false()
	assert_array(Array(demo.match_rules.get_winners())).contains_exactly([demo.RED])
	assert_str(demo.match_text).is_equal("DEFEAT")
	assert_int(demo.match_rules.get_alive_tagged(demo.RED, demo.HQ_TAG)).is_equal(1)


func test_attack_order_needs_a_live_target(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	assert_int(demo.order_attack(EntityId.pack(999, 1))).is_equal(0)
	assert_int(demo.phase).is_equal(demo.Phase.FORMING)
	assert_int(demo.order_attack(demo.target_id)).is_equal(demo.ALPHA_SIZE + demo.BRAVO_SIZE)


func test_a_fallen_member_leaves_its_squad_and_the_next_one_leads(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	var leader: int = demo.bravo.get_leader()
	var unit: Node = demo.units[leader]
	unit.health.apply_damage(unit.health.max_health)
	assert_bool(demo.bravo.contains(leader)).is_false()
	assert_int(demo.bravo.get_size()).is_equal(demo.BRAVO_SIZE - 1)
	assert_int(demo.bravo.get_leader()).is_not_equal(leader)
	assert_bool(demo.is_alive(demo.bravo.get_leader())).is_true()


func test_overlay_shows_health_cooldowns_and_targets(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	demo.order_attack(demo.target_id)
	for i in 3:
		demo.step()
	var overlay: Node = demo.get_children().filter(func(n: Node) -> bool: return "texts" in n)[0]
	var caster_text: String = overlay.texts[demo.bravo.get_leader()]
	assert_str(caster_text).contains("hp").contains("atk").contains("bolt")
	assert_str(overlay.texts[demo.alpha.get_leader()]).contains("-> %s" % (demo.units[demo.target_id] as Node).name)


func test_the_target_is_heavily_armored(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	# #337: one damage type table; blades and arrows do less to the heavy target, the energy bolt more.
	var demo := _boot(dimension)
	var target: Node = demo.units[demo.target_id]
	assert_str(target.health.armor_class).is_equal(demo.HEAVY)
	var source: int = demo.bravo.get_leader()
	# #378: the energy shield takes the first hit: 20 energy is 40 against plasma and breaks it exactly.
	assert_int(target.health.apply_damage(20, source, demo.ENERGY, DamageableComponent.DamageSource.ABILITY)).is_equal(0)
	assert_bool(target.shield.is_broken()).is_true()
	assert_int(target.health.apply_damage(5, source, demo.BLADE)).is_equal(3)
	assert_int(target.health.apply_damage(4, source, demo.KINETIC, DamageableComponent.DamageSource.PROJECTILE)).is_equal(3)
	assert_int(target.health.apply_damage(20, source, demo.ENERGY, DamageableComponent.DamageSource.ABILITY)).is_equal(30)
	var guard: Node = demo.units[EntityId.pack(EntityId.index_of(demo.target_id) + 1, 1)]
	assert_int(guard.health.apply_damage(5, source, demo.BLADE)).is_equal(5)


func test_the_target_has_a_regenerating_shield(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	# #378: arrows do half against the shield, the shield regenerates after its delay, and the events come once.
	var demo := _boot(dimension)
	var target: Node = demo.units[demo.target_id]
	var source: int = demo.bravo.get_leader()
	assert_int(demo.shield_of(demo.target_id)).is_equal(demo.SHIELD_MAX)
	assert_int(target.health.apply_damage(4, source, demo.KINETIC, DamageableComponent.DamageSource.PROJECTILE)).is_equal(0)
	assert_int(demo.shield_of(demo.target_id)).is_equal(demo.SHIELD_MAX - 2)
	# 20 energy is 40 against the shield: it takes 38 and breaks, the rest (1 raw) is 1.5 -> 2 against heavy armor.
	assert_int(target.health.apply_damage(20, source, demo.ENERGY, DamageableComponent.DamageSource.ABILITY)).is_equal(2)
	assert_int(demo.shield_breaks).is_equal(1)
	assert_int(demo.shield_absorbed).is_equal(demo.SHIELD_MAX)
	target.shield.tick(demo.SHIELD_DELAY)
	assert_int(demo.shield_of(demo.target_id)).is_equal(0)
	target.shield.tick(1.0)
	assert_int(demo.shield_of(demo.target_id)).is_equal(int(demo.SHIELD_REGEN))
	target.shield.tick(10.0)
	assert_int(demo.shield_of(demo.target_id)).is_equal(demo.SHIELD_MAX)
	assert_int(demo.shield_restores).is_equal(1)
	var overlay: Node = demo.get_children().filter(func(n: Node) -> bool: return "texts" in n)[0]
	overlay.refresh()
	assert_str(overlay.texts[demo.target_id]).contains("%d/%d shield" % [demo.SHIELD_MAX, demo.SHIELD_MAX])


func test_the_bolt_is_an_energy_ability(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	# The bolt's handler applies energy damage as an ability hit; the combat channel carries the type.
	var demo := _boot(dimension)
	var hits := []
	demo.combat_channel.subscribe(func(event: GameEvent) -> void:
		if event.name == GameEvents.DAMAGE_APPLIED and event.payload["kind"] == DamageableComponent.DamageSource.ABILITY:
			hits.append(String(event.payload["damage_type"])))
	demo.order_attack(demo.target_id)
	var steps := 0
	while hits.is_empty() and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_array(hits).contains([String(demo.ENERGY)])


func test_idle_red_units_acquire_by_stance(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	# #339: red has no orders. The aggressive sentry acquires a blue unit, chases it within its leash and hits it;
	# the guards hold their post. After the scenario the blue units walk back out of reach and the sentry returns.
	var demo := _boot(dimension)
	var sentry: Node = demo.units[demo.sentry_id]
	var guards: Array = demo.units.values().filter(func(u: Node) -> bool:
		return u.team == demo.RED and u.stance == UnitStances.Stance.HOLD)
	assert_int(guards.size()).is_equal(2)
	var guard_posts: Array = guards.map(func(u: Node) -> Vector2: return u.pos)
	var sentry_hits := [0]
	demo.combat_channel.subscribe(func(e: GameEvent) -> void:
		if e.name == GameEvents.DAMAGE_APPLIED and e.other == demo.sentry_id:
			sentry_hits[0] += 1)
	var acquired := EntityId.INVALID
	var farthest := 0.0
	var steps := 0
	while demo.phase != demo.Phase.DONE and steps < MAX_STEPS:
		demo.step()
		steps += 1
		if sentry.auto_target != EntityId.INVALID and acquired == EntityId.INVALID:
			acquired = sentry.auto_target
		farthest = maxf(farthest, sentry.pos.distance_to(demo.SENTRY_POS))
	assert_int(demo.phase).is_equal(demo.Phase.DONE)
	assert_int(acquired).override_failure_message("the sentry never acquired a target").is_not_equal(EntityId.INVALID)
	assert_int(demo.units[acquired].team).is_equal(demo.BLUE)
	assert_int(sentry_hits[0]).override_failure_message("the sentry never hit").is_greater(0)
	assert_float(farthest).is_greater(0.5)
	assert_float(farthest).is_less_equal(demo.SENTRY_LEASH + 0.3)
	assert_array(guards.map(func(u: Node) -> Vector2: return u.pos)).is_equal(guard_posts)
	var overlay: Node = demo.get_children().filter(func(n: Node) -> bool: return "texts" in n)[0]
	assert_str(overlay.texts[demo.sentry_id]).contains("aggressive")
	for i in 600:
		demo.step()
	if sentry.is_alive():
		assert_int(sentry.auto_target).is_equal(EntityId.INVALID)
		assert_float(sentry.pos.distance_to(demo.SENTRY_POS)).is_less_equal(0.1)


func test_melee_strikes_the_building_from_beside_its_wall(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	# #380: the target is a building with a footprint wider than twice Alpha's reach. Alpha's blades land from
	# outside the footprint, where the building's centre is out of their range.
	var demo := _boot(dimension)
	var strikers := {}
	demo.combat_channel.subscribe(func(e: GameEvent) -> void:
		if e.name == GameEvents.DAMAGE_APPLIED and e.subject == demo.target_id and demo.alpha.contains(e.other):
			strikers[e.other] = (demo.units[e.other] as Node).pos)
	var steps := 0
	while strikers.is_empty() and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_bool(strikers.is_empty()).override_failure_message("Alpha never struck the building").is_false()
	var half: Vector2 = demo.TARGET_FOOTPRINT * 0.5
	for id: int in strikers:
		var pos: Vector2 = strikers[id]
		var reach: float = (demo.units[id] as Node).attack.get_range()
		var offset: Vector2 = (pos - demo.TARGET_POS).abs()
		assert_bool(offset.x > half.x or offset.y > half.y).override_failure_message("striker inside the footprint").is_true()
		assert_float(pos.distance_to(demo.TARGET_POS)).is_greater(reach)


## #413: the selection panel shows blue's selection: seven cards grouped by kind, one unit's health, order and
## target, narrowing and removing through the cards, and a unit destroyed while selected.
func test_the_selection_panel_shows_the_blue_units(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	var panel: SelectionPanel = demo.selection_panel
	var model := panel.model
	assert_bool(panel.visible).is_true()
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.MULTI)
	assert_int(model.card_count()).is_equal(demo.ALPHA_SIZE + demo.BRAVO_SIZE)
	var names := []
	for i in model.card_count():
		names.append(model.get_card_name(i))
	assert_array(names).is_equal(["Swordsman", "Swordsman", "Swordsman", "Swordsman", "Archer", "Archer", "Mortar"])
	assert_object(model.get_card_icon(0)).is_not_null()
	# Ctrl on an archer: both archers; Shift on one of them: the other; a click on a swordsman: only it.
	model.press_card(4, false, true)
	assert_int(demo.selection.get_selected_ids().size()).is_equal(2)
	model.press_card(0, true)
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.SINGLE)
	assert_str(model.get_card_name(0)).is_equal("Archer")
	demo.select_blue()
	var swordsman: int = model.get_card_ids(0)[0]
	model.press_card(0)
	assert_array(demo.selection.get_selected_ids()).is_equal([swordsman])
	assert_str(model.get_order_text(0)).is_equal("move")
	var steps := 0
	while demo.phase == demo.Phase.FORMING and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_str(model.get_order_text(0)).is_equal("attack")
	assert_str(model.get_target_text(0)).is_equal("Headquarters")
	assert_str(model.get_health_text(0)).is_equal("40 / 40")
	var unit: Node = demo.units[swordsman]
	unit.health.apply_damage(15)
	assert_str(model.get_health_text(0)).is_equal("25 / 40")
	# Destroyed while selected: the card goes, and the unit leaves the selection.
	unit.health.apply_damage(25)
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.EMPTY)
	assert_bool(panel.visible).is_false()
	assert_array(demo.selection.get_selected_ids()).is_empty()
	demo.select_blue()
	assert_int(model.card_count()).is_equal(demo.ALPHA_SIZE + demo.BRAVO_SIZE - 1)


## #415: Bravo is the HUD's selection. Its command card shows the four orders and the leader's bolt with the
## cooldown sweep; Hold reaches the units through the CommandManager, and a bolt aimed with a click on the
## target reaches the ability runtime (out of range while Bravo still forms up).
func test_the_command_card_orders_bravo_and_aims_the_bolt(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	var card: CommandCard = demo.command_card
	var model: CommandCardModel = card.model
	assert_array(Array(demo.hud.warnings)).is_empty()
	# Bravo is two archers and a mortar: the archers lead, and the bolt is the Bravo leader's.
	var bravo_ids: Array[int] = []
	bravo_ids.assign(demo.bravo.get_members())
	demo.selection.select_ids(bravo_ids)
	assert_str(String(model.get_leading_kind())).is_equal("archer")
	var ids := []
	for i in model.button_count():
		ids.append(String(model.get_button(i).id))
	assert_array(ids).is_equal(["move", "stop", "hold", "attack_move", "bolt"])
	var bolt_button := card.get_cell_button(Vector2i(0, 1))
	assert_str(bolt_button.text).is_equal("Bolt")
	assert_str((bolt_button.get_node(^"Hotkey") as Label).text).is_equal("B")
	# Hold: every Bravo unit stands still, through the CommandManager and the registry.
	for i in 5:
		demo.step()
	card.get_cell_button(Vector2i(2, 0)).pressed.emit()
	demo.commands.dispatch()
	for id in demo.bravo.get_members():
		var unit: Node = demo.units[id]
		assert_vector(unit.goal).is_equal(unit.pos)
	# The bolt is entity-targeted: the button starts ability targeting for the leader's slot.
	bolt_button.pressed.emit()
	assert_str(String(demo.commands.get_targeting_type())).is_equal(String(Command.ABILITY))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var target: Node = demo.units[demo.target_id]
	var picking := Picking.for_viewport(demo.get_viewport())
	var world: Variant = Vector3(target.pos.x, 0.5, target.pos.y) if dimension == 3 else GenreDemoView.from_ground(2, target.pos)
	var issued: Array = demo.commands.issue_targeted(picking.world_to_screen(world))
	assert_int(issued.size()).is_equal(1)
	assert_int((issued[0] as Command).target_id).is_equal(demo.target_id)
	demo.commands.dispatch()
	demo.step()
	assert_int(demo.bolt_refusals.get("out_of_range", 0)).is_equal(1)
	# A cast that lands starts the sweep on the card.
	demo.bolt_ticks.clear()
	var steps := 0
	while demo.bolt_ticks.is_empty() and steps < MAX_STEPS:
		if demo.phase == demo.Phase.FORMING and steps > 300:
			demo.order_attack(demo.target_id)
		demo.step()
		steps += 1
	assert_bool(bolt_button.disabled).is_true()
	assert_bool((bolt_button.get_node(^"Cooldown") as ProgressBar).visible).is_true()
	assert_str(bolt_button.tooltip_text).contains("Cooling down")


## #415: a new Bravo leader takes the bolt slot with the cooldown left by the last cast, and the fallen
## leader's pick collider is turned off, so a click cannot aim at the wreck.
func test_the_bolt_keeps_its_cooldown_across_a_new_leader(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	demo.order_attack(demo.target_id)
	var steps := 0
	while demo.bolt_ticks.is_empty() and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_array(demo.bolt_ticks).is_not_empty()
	var cooldown: float = demo.bolt_cooldown()
	assert_float(cooldown).is_greater(0.0)
	var leader: int = demo.bravo.get_leader()
	var unit: Node = demo.units[leader]
	unit.health.apply_damage(unit.health.max_health)
	demo.step()
	assert_int(demo.bolt_owner).is_not_equal(leader)
	assert_float(demo.bolt_cooldown()).is_equal_approx(cooldown - demo.STEP, 0.001)
	await get_tree().physics_frame
	assert_bool(unit._pick_shape.disabled).is_true()
