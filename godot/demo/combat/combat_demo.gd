extends Node
## Combat and squads demo (M6-08): two squads form up, take one attack order each, and destroy a
## guarded target with melee strikes, projectiles and an ability on a cooldown. One script set for 2D
## and 3D; the scenes differ only in `dimension`.
##
## Built from public modules only:
## - SquadRegistryBridge / SquadBridge (C-19): membership, leaders, and every order. The demo orders a
##   squad, never a unit; the squad fans the order out as move_requested / attack_requested signals.
## - FormationLayout (C-11): the formation slots of a move order.
## - AttackBridge (C-16): range, team and cooldown of every attack. The red target is a building with a
##   TARGET_FOOTPRINT (#380): range is measured to the nearest point of its footprint, so Alpha's melee units
##   strike it from beside its wall, although its centre is farther away than their reach.
## - DamageableComponent (C-16, M6-01): every health change, E-04 on the combat channel. Hits are typed
##   (#337): one DamageTypeMatrixResource scales them by damage type and armor class; the red target is
##   heavily armored, so blades and arrows do less to it and the energy bolt more.
## - ProjectileSimulationBridge + ProjectilePresenter (M6-03): ranged hits; damage arrives through one
##   sink callable, the visuals only follow.
## - AreaDamageBridge (#341): Bravo's last unit fires an arcing shell with a blast. On impact the area
##   damage hits every enemy within SHELL_RADIUS of the target, less with distance (linear falloff), in
##   EntityId order through its own sink; blue units in the blast are spared (no friendly fire).
## - AbilityRuntimeBridge (M10-02): the "bolt" ability of Bravo's leader, its range, cooldown and target rule. The
##   demo grants the slot to the current leader, submits a cast every step while attacking, ticks the bridge with
##   the fixed step and counts the refusals from drain_results(); the handler applies the energy damage.
## - MatchRulesBridge (#345): the match state. Blue is defeated when every blue unit is destroyed, red
##   when its headquarters (the target, tagged "hq") is; the banner shows victory or defeat from blue's side.
## - TargetAcquisitionBridge + UnitStances (#339): red has no orders. Its guards hold (they fire at the nearest
##   visible blue unit in weapon range and never move) and a sentry stands aggressive: it acquires blue units
##   within its acquisition radius, chases them within its leash and walks back to its post when they leave.
##   One `step` per tick decides for every red unit; hits are reported with `notify_attacked` (return fire).
## - ShieldComponent (#378): the red target carries an energy shield in the `plasma` armor class. Hits drain it
##   before health (arrows do half against it, the energy bolt double), the hit that breaks it carries the rest to
##   the heavy armor, and it regenerates after SHIELD_DELAY seconds without a hit. The demo ticks it with the step.
## - CombatFx2D / CombatFx3D (#314): pooled muzzle flashes, tracers, impacts, destruction bursts and
##   damage smoke, played from the combat channel and the attack calls; presentation only.
##   The destruction burst is the demo's own scene (#376): `effects/destruction_2d.tscn` / `_3d.tscn`, plain
##   particles the pool instantiates once per slot and restarts, kept busy DESTRUCTION_SECONDS.
## - BattlefieldMarks2D / BattlefieldMarks3D (#377): a fallen unit throws pooled debris that lands and fades,
##   and leaves a scorch mark; the target leaves bigger red chunks and a crater. Each unit's DebrisProfile says
##   what; presentation only, from the same combat channel.
## - HudContext + SelectionPanel (#413): an EntityRegistry gives every unit its EntityId and a SelectionManager
##   (blue's) holds the selection; it starts with every blue unit. The panel shows the selection from
##   selection_changed, the combat channel and the orders channel, with names and icons from a small Catalog.
##   Click a card to select only that unit, Shift-click to remove it, Ctrl-click to select its kind; Space
##   selects every live blue unit again. The SelectionManager reads no input, so the world takes no selection
##   clicks, and a fallen blue unit leaves the selection through select_ids.
## - HUD command card (#415): the CommandCard shows the orders every selected blue unit takes (Move, Stop, Hold,
##   Attack-move) and the abilities of the leading kind: select the archers (Ctrl-click an archer's card) to see
##   the leader's bolt with its cooldown sweep. A CommandManager for blue reads the same selection (the
##   SelectionManager's selection_channel) and carries the card's orders and a bolt aimed by a click to the units;
##   a unit's collider lets the click pick it.
## The script itself only moves units toward their order and picks the next scripted phase.

const CombatUnit := preload("res://demo/combat/combat_unit.gd")
const CombatOverlay := preload("res://demo/combat/combat_overlay.gd")
## The demo's own destruction burst (#376), replacing the presenters' built-in one.
const DESTRUCTION_2D := preload("res://demo/combat/effects/destruction_2d.tscn")
const DESTRUCTION_3D := preload("res://demo/combat/effects/destruction_3d.tscn")
## Its particles live 1.3 s, longer than the built-in burst's slot.
const DESTRUCTION_SECONDS := 1.4

const STEP := 1.0 / 30.0
const SPEED := 4.0
const BLUE := 0
const RED := 1
const ALPHA_ANCHOR := Vector2(-3, -3)
const BRAVO_ANCHOR := Vector2(-4, 3)
const TARGET_POS := Vector2(8, 0)
## The target building's footprint (#380), full width and depth: wider than twice Alpha's melee reach.
const TARGET_FOOTPRINT := Vector2(3, 3)
const ALPHA_SIZE := 4
const BRAVO_SIZE := 3
const BOLT_COOLDOWN := 3.0
const BOLT_DAMAGE := 20
const BOLT_RANGE := 9.0
## The orders a blue unit takes from the command card or a right click (#415).
const UNIT_ORDERS: Array[StringName] = [Command.MOVE, Command.STOP, Command.HOLD, Command.ATTACK_MOVE]
const COMMAND_CARD_SCENE := "res://addons/cohors/ui/command_card/command_card.tscn"
## Blast radius of the shell (#341): it reaches the guards beside the target.
const SHELL_RADIUS := 4.5
## Red's sentry (#339): its post, scan radius and leash. It stands outside the shell's blast and acquires
## Bravo while Bravo fires at the target.
const SENTRY_POS := Vector2(3, 6)
const SENTRY_ACQUISITION := 6.0
const SENTRY_LEASH := 4.0
## Damage types of the three paths and the armor classes of the units (#337).
const BLADE := &"blade"
const KINETIC := &"kinetic"
const ENERGY := &"energy"
const LIGHT := &"light"
const HEAVY := &"heavy"
## The armor class of the target's energy shield (#378).
const PLASMA := &"plasma"
## The target's shield: value, regeneration per second and the delay after the last hit.
const SHIELD_MAX := 40
const SHIELD_REGEN := 5.0
const SHIELD_DELAY := 3.0
## The tag of red's key entity (#345).
const HQ_TAG := "hq"
const SELECTION_PANEL_SCENE := "res://addons/cohors/ui/selection_panel/selection_panel.tscn"
## The kinds of the units, entry ids of `catalog` (#413).
const SWORDSMAN := &"swordsman"
const ARCHER := &"archer"
const MORTAR := &"mortar"
const HEADQUARTERS := &"headquarters"
const GUARD := &"guard"
const SENTRY := &"sentry"

enum Phase { FORMING, ATTACKING, DONE }

## The scripted scenario reached its end: the target is destroyed.
signal scenario_completed()

@export_enum("2D:2", "3D:3") var dimension := 2
## Steps itself from _process when true; tests turn it off and call step().
@export var autoplay := true
## Plays the pooled combat effects (CombatFx2D / CombatFx3D).
@export var effects := true
## Leaves debris and ground marks where units fall (BattlefieldMarks2D / BattlefieldMarks3D).
@export var marks := true

var squads := SquadRegistryBridge.new()
## Melee squad.
var alpha: SquadBridge
## Ranged squad; its leader holds the bolt ability.
var bravo: SquadBridge
var layout := FormationLayout.new()
var projectiles := ProjectileSimulationBridge.new()
## Where the shell's blast goes (#341); it reads the same live units as the projectiles.
var area := AreaDamageBridge.new()
## Picks the targets of red's units by stance (#339). The demo has no fog, so every team sees everything.
var acquisition := TargetAcquisitionBridge.new()
## Red's aggressive sentry (#339).
var sentry_id := EntityId.INVALID
var presenter: ProjectilePresenter
## CombatFx2D or CombatFx3D, or null when `effects` is off.
var fx: Node
## BattlefieldMarks2D or BattlefieldMarks3D, or null when `marks` is off.
var battlefield: Node
## What a fallen unit leaves, and what the destroyed target leaves (#377).
var unit_debris := DebrisProfile.new()
var target_debris := DebrisProfile.new()
## The bolt's runtime (M10-02): the slot of Bravo's leader, its cooldown and target rule.
var abilities := AbilityRuntimeBridge.new()
## The leader holding the bolt slot, and the slot.
var bolt_owner := EntityId.INVALID
var bolt_slot := -1
var combat_channel := EventChannel.new()
var orders_channel := EventChannel.new()
## Blue's SELECTION_CHANGED (#415): the SelectionManager's events, read by the command card and the CommandManager.
var selection_channel := EventChannel.new()
## Orders from the command card and right clicks, for blue (#415).
var commands := CommandManager.new()
var command_card: CommandCard
## EntityId -> CombatUnit
var units: Dictionary = {}
var target_id := EntityId.INVALID
var phase := Phase.FORMING
var ticks := 0
## The damage type table every unit's DamageableComponent resolves hits with.
var damage_types := DamageTypeMatrixResource.new()
## Health removed per damage path: melee, projectile, ability, area (the shell's blast).
var damage_by_kind := {"melee": 0, "projectile": 0, "ability": 0, "area": 0}
## Damage the target's shield absorbed (#378), and how often it broke and came back.
var shield_absorbed := 0
var shield_breaks := 0
var shield_restores := 0
## Health removed by blasts, per EntityId.
var area_damage_by_target: Dictionary = {}
## The tick of every accepted bolt, and the bridge's refusals by reason.
var bolt_ticks: Array[int] = []
var bolt_refusals: Dictionary = {}
var log_combat: Array[StringName] = []
var log_orders: Array[StringName] = []
## Squad orders as "<squad id> <kind> <recipients>", from SquadBridge.order_issued.
var squad_orders: Array[String] = []
## Match state (#345): every destroyed unit is reported, and one commit per step checks the defeat conditions.
var match_rules := MatchRulesBridge.new()
## The drained match events: team_defeated, then match_ended.
var match_events: Array[Dictionary] = []
## Empty while the match runs, then "VICTORY", "DEFEAT" or "DRAW" from blue's side.
var match_text := ""
## Every unit's EntityId comes from here, so the SelectionManager resolves them (#413).
var registry := EntityRegistry.new()
## Blue's selection; the panel changes it through select_ids only.
var selection: SelectionManager
## What the selection panel names the units with: one entry per kind, with a display name and an icon.
var catalog := Catalog.new()
## The HUD (#413): its context and the selection panel in it.
var hud: HudContext
var selection_panel: SelectionPanel

var _overlay: CombatOverlay
# The projectile root; the 2D one maps world units to pixels, so the effects sit under it too.
var _world_root: Node
var _arrow := ProjectileData.new()
var _shell := ProjectileData.new()
var _acc := 0.0
var _label := Label.new()
var _banner := Label.new()


func _ready() -> void:
	GenreDemoView.camera(dimension, self)
	add_child(registry)
	layout.kind = FormationLayout.Kind.GRID
	layout.spacing = 1.5
	layout.ranks = 2
	combat_channel.domain = &"combat"
	orders_channel.domain = &"orders"
	orders_channel.warn_without_listeners = false
	selection_channel.domain = &"selection"
	selection_channel.warn_without_listeners = false
	combat_channel.subscribe(_on_combat_event)
	orders_channel.subscribe(func(e: GameEvent) -> void: log_orders.append(e.name))
	_setup_damage_types()
	_setup_projectiles()
	_setup_bolt()
	_setup_fx()
	_setup_marks()
	_setup_match()
	alpha = squads.create_squad(1)
	bravo = squads.create_squad(2)
	for squad: SquadBridge in [alpha, bravo]:
		squad.move_requested.connect(_on_move_requested)
		squad.attack_requested.connect(_on_attack_requested)
		squad.order_issued.connect(func(id: int, kind: String, recipients: int) -> void:
			squad_orders.append("%d %s %d" % [id, kind, recipients]))
	var batch := []
	for i in ALPHA_SIZE:
		var member := _spawn(BLUE, Vector2(-11, -5.5 + i * 1.5), 40, 1.5, 5, 0.6, Color(0.3, 0.6, 0.9))
		(units[member] as CombatUnit).damage_type = BLADE
		(units[member] as CombatUnit).kind = SWORDSMAN
		batch.append({"op": "add", "squad": alpha.get_squad(), "member": member})
	for i in BRAVO_SIZE:
		var id := _spawn(BLUE, Vector2(-11, 2 + i * 1.5), 30, 7.0, 4, 1.0, Color(0.35, 0.85, 0.75))
		(units[id] as CombatUnit).projectile = _shell if i == BRAVO_SIZE - 1 else _arrow
		(units[id] as CombatUnit).kind = MORTAR if i == BRAVO_SIZE - 1 else ARCHER
		batch.append({"op": "add", "squad": bravo.get_squad(), "member": id})
	var failures := squads.apply(batch)
	assert(failures.is_empty(), "squad setup failed: %s" % [failures])
	target_id = _spawn(RED, TARGET_POS, 200, 0.0, 0, 0.0, Color(0.85, 0.2, 0.2), TARGET_FOOTPRINT.x, HEAVY,
			PackedStringArray([HQ_TAG]), true)
	(units[target_id] as CombatUnit).debris_profile = target_debris
	(units[target_id] as CombatUnit).target_size = TARGET_FOOTPRINT
	(units[target_id] as CombatUnit).kind = HEADQUARTERS
	acquisition.reveal_all()
	for offset: Vector2 in [Vector2(-2, -2), Vector2(-2, 2)]:
		var guard := _spawn(RED, TARGET_POS + offset, 40, 2.5, 4, 0.8, Color(0.9, 0.5, 0.2))
		_add_stance(guard, UnitStances.Stance.HOLD)
		(units[guard] as CombatUnit).kind = GUARD
	sentry_id = _spawn(RED, SENTRY_POS, 30, 2.0, 2, 1.0, Color(0.95, 0.35, 0.6))
	(units[sentry_id] as CombatUnit).kind = SENTRY
	(units[sentry_id] as CombatUnit).mobile = true
	_add_stance(sentry_id, UnitStances.Stance.AGGRESSIVE, SENTRY_ACQUISITION, SENTRY_LEASH)
	_overlay = CombatOverlay.new()
	_overlay.demo = self
	add_child(_overlay)
	var layer := CanvasLayer.new()
	layer.add_child(_label)
	layer.add_child(_banner)
	add_child(layer)
	_make_hud()
	_setup_commands()
	select_blue()
	order_formation()
	_sync_bolt()
	_refresh()


## Space: every live blue unit is selected again (#413).
func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_SPACE:
		select_blue()
		get_viewport().set_input_as_handled()


## Selects every live blue unit, in EntityId order, through SelectionManager.select_ids.
func select_blue() -> void:
	var ids: Array[int] = []
	for id: int in units:
		if (units[id] as CombatUnit).team == BLUE and is_alive(id):
			ids.append(id)
	ids.sort()
	selection.select_ids(ids)


func _process(delta: float) -> void:
	if presenter != null:
		presenter.sync(_acc / STEP)
	if not autoplay:
		return
	_acc += delta
	while _acc >= STEP:
		_acc -= STEP
		step()


func _exit_tree() -> void:
	if presenter != null:
		presenter.release()


## Squad order: each squad moves into its formation around its anchor. Returns the recipients.
func order_formation() -> int:
	phase = Phase.FORMING
	return _order_move(alpha, ALPHA_ANCHOR) + _order_move(bravo, BRAVO_ANCHOR)


## Squad order: both squads attack `target`. Returns the recipients; 0 when it is not a live unit.
func order_attack(target: int) -> int:
	if not is_alive(target):
		return 0
	phase = Phase.ATTACKING
	return alpha.issue_attack(target) + bravo.issue_attack(target)


func is_alive(id: int) -> bool:
	return units.has(id) and (units[id] as CombatUnit).is_alive()


func health_of(id: int) -> int:
	return (units[id] as CombatUnit).health.current_health if units.has(id) else 0


## The unit's shield value (#378); 0 without a shield.
func shield_of(id: int) -> int:
	if not units.has(id) or (units[id] as CombatUnit).shield == null:
		return 0
	return (units[id] as CombatUnit).shield.get_current()


func is_formed() -> bool:
	for squad: SquadBridge in [alpha, bravo]:
		for id in squad.get_members():
			var unit: CombatUnit = units[id]
			if unit.pos.distance_to(unit.goal) > 0.05:
				return false
	return true


## One fixed step: cooldowns, movement, target acquisition, projectiles, attacks, the ability, then the
## scripted phase. Units act in ID order so a run repeats.
func step() -> void:
	ticks += 1
	var ids := units.keys()
	ids.sort()
	for id in ids:
		var ticked: CombatUnit = units[id]
		ticked.attack.tick(STEP)
		if ticked.shield != null:
			ticked.shield.tick(STEP)
	_sync_bolt()
	for id in ids:
		var unit: CombatUnit = units[id]
		if unit.is_alive():
			_move(unit)
	_publish_targets()
	_acquire()
	projectiles.step(STEP)
	presenter.flush_effects()
	for id in ids:
		var unit: CombatUnit = units[id]
		if unit.is_alive() and unit.attack.get_damage() > 0:
			_try_attack(unit)
	_try_bolt()
	if phase == Phase.FORMING and is_formed():
		order_attack(target_id)
	_commit_match()
	_overlay.refresh()
	_refresh()


## The live target of `unit`: its order's target for blue, the acquisition bridge's choice for red (#339).
func target_of(unit: CombatUnit) -> CombatUnit:
	var id := unit.target if unit.stance < 0 else unit.auto_target
	return units[id] if is_alive(id) else null


func _order_move(squad: SquadBridge, anchor: Vector2) -> int:
	var positions := {}
	for id in squad.get_members():
		positions[id] = (units[id] as CombatUnit).pos
	var slots := PackedVector2Array()
	for offset in layout.get_slots_2d(squad.get_size()):
		slots.append(anchor + offset)
	return squad.issue_move(anchor, slots, positions)


func _on_move_requested(member: int, destination: Vector2) -> void:
	var unit: CombatUnit = units[member]
	unit.goal = destination
	unit.target = EntityId.INVALID
	orders_channel.emit(GameEvent.create(GameEvents.ORDER_ISSUED, member, EntityId.INVALID, destination, {"command": Command.MOVE}))


func _on_attack_requested(member: int, target: int) -> void:
	(units[member] as CombatUnit).target = target
	orders_channel.emit(GameEvent.create(GameEvents.ORDER_ISSUED, member, target, null, {"command": Command.ATTACK}))


func _move(unit: CombatUnit) -> void:
	if not unit.mobile:
		return
	var goal := unit.goal
	var enemy := target_of(unit) if unit.stance < 0 else null
	if enemy != null:
		# Close in until the bridge puts the target in range: to the nearest point of its extent (#380).
		var reached := unit.attack.in_range(unit.pos, enemy.pos, TargetExtents.radius_of(enemy), TargetExtents.size_of(enemy))
		goal = unit.pos if reached else enemy.pos
	elif unit.stance >= 0:
		# A stance unit moves only when the bridge says chase or return.
		var moving := unit.auto_action == UnitStances.Action.CHASE or unit.auto_action == UnitStances.Action.RETURN
		goal = unit.auto_move if moving else unit.pos
	unit.pos = unit.pos.move_toward(goal, SPEED * STEP)
	GenreDemoView.place(dimension, unit.visual, unit.pos)


func _try_attack(unit: CombatUnit) -> void:
	var enemy := target_of(unit)
	if enemy == null or (unit.stance >= 0 and unit.auto_action != UnitStances.Action.ATTACK):
		return
	var reason: String = unit.attack.check(unit.pos, 0.0, unit.team, enemy.pos, 0.0, enemy.team, enemy.is_alive(), true,
		TargetLayers.GROUND, null, TargetExtents.radius_of(enemy), TargetExtents.size_of(enemy))
	if reason == "on_cooldown" or reason == "out_of_range":
		return
	if not reason.is_empty():
		orders_channel.emit(GameEvent.create(GameEvents.ORDER_FAILED, unit.entity_id, enemy.entity_id, null, {"reason": reason}))
		return
	unit.attack.start()
	if unit.is_ranged():
		unit.projectile.spawn(projectiles, unit.entity_id, enemy.entity_id, Vector3(unit.pos.x, 0.5, unit.pos.y), unit.team)
		if fx != null:
			fx.on_attack(unit.entity_id, enemy.entity_id, false)
	else:
		damage_by_kind["melee"] += enemy.health.apply_damage(unit.attack.get_damage(), unit.entity_id,
				unit.damage_type, DamageableComponent.DamageSource.ATTACK)


## Bravo's current leader casts the bolt at the attack target every step; the bridge accepts it when it is in
## range and off cooldown, at this step's tick, and every refusal is counted by reason.
func _try_bolt() -> void:
	var caster := bravo.get_leader()
	if phase == Phase.ATTACKING and is_alive(caster) and caster == bolt_owner and units.has(target_id):
		abilities.submit(caster, bolt_slot, Command.ABILITY_TARGET_ENTITY, target_id, 0.0, 0.0)
	abilities.tick(ticks)
	for result: Dictionary in abilities.drain_results():
		if result["outcome"] != "Succeeded":
			bolt_refusals[result["reason"]] = bolt_refusals.get(result["reason"], 0) + 1


## The bolt goes with Bravo's leadership: a new leader gets the slot with its remaining cooldown, and the
## command card reads it.
func _sync_bolt() -> void:
	var leader := bravo.get_leader()
	if leader == bolt_owner:
		return
	# The slot keeps its cooldown: a new leader cannot cast before the last cast's cooldown ran out.
	var cooldown := 0
	if bolt_owner != EntityId.INVALID:
		cooldown = abilities.get_cooldown_remaining(bolt_owner, bolt_slot)
		abilities.remove_owner(bolt_owner)
	bolt_owner = leader if is_alive(leader) else EntityId.INVALID
	bolt_slot = abilities.grant(bolt_owner, "bolt") if bolt_owner != EntityId.INVALID else -1
	if bolt_slot >= 0:
		abilities.set_cooldown_remaining(bolt_owner, bolt_slot, cooldown)
	# Ability grants have no signal: the command card reads the slots again.
	if command_card != null:
		command_card.model.refresh()


## The bolt's remaining cooldown in seconds (0 when ready or without a leader).
func bolt_cooldown() -> float:
	return abilities.get_cooldown_remaining(bolt_owner, bolt_slot) * STEP if bolt_slot >= 0 else 0.0


## The projectile simulation and the area damage see every live unit at its position (0.5 m up, where
## projectiles aim and blasts burst).
func _publish_targets() -> void:
	var ids := PackedInt64Array()
	var positions := PackedVector3Array()
	var ground := PackedVector2Array()
	var teams := PackedInt32Array()
	var layers := PackedInt32Array()
	var heights := PackedFloat32Array()
	var radii := PackedFloat32Array()
	var sizes := PackedVector2Array()
	for unit: CombatUnit in units.values():
		if unit.is_alive():
			ids.append(unit.entity_id)
			positions.append(Vector3(unit.pos.x, 0.5, unit.pos.y))
			ground.append(unit.pos)
			teams.append(unit.team)
			layers.append(TargetLayers.GROUND)
			heights.append(0.5)
			radii.append(TargetExtents.radius_of(unit))
			sizes.append(TargetExtents.size_of(unit))
	projectiles.set_targets(ids, positions, layers)
	var states := PackedFloat32Array()
	for i in ids.size():
		states.append_array([ground[i].x, ground[i].y, heights[i], teams[i], 1.0, layers[i]])
	abilities.set_target_states(ids, states)
	area.set_targets(ids, ground, teams, layers, heights)
	area.set_target_extents(radii, sizes)
	acquisition.set_targets(ids, ground, teams, layers)
	acquisition.set_target_extents(radii, sizes)


## One acquisition step for every stance unit (#339): each keeps a valid target, scans on its scan ticks, and
## gets an action (attack, chase, return or idle) that _move and _try_attack follow.
func _acquire() -> void:
	var decisions := acquisition.step(ticks)
	var ids: PackedInt64Array = decisions["ids"]
	for i in ids.size():
		var unit: CombatUnit = units[ids[i]]
		unit.auto_target = decisions["targets"][i]
		unit.auto_action = decisions["actions"][i]
		unit.auto_move = decisions["move_to"][i]


# A stance unit (#339) has no orders; the bridge reads its position and team from the target table.
func _add_stance(id: int, stance: int, acquisition_radius := 0.0, leash := 0.0) -> void:
	var unit: CombatUnit = units[id]
	unit.stance = stance
	var added := acquisition.set_unit(id, {"stance": stance, "range": unit.attack.get_range(),
		"target_layers": unit.attack.get_target_layers(), "acquisition_radius": acquisition_radius, "leash": leash,
		"return_tolerance": 0.1})
	assert(added, "stance unit rejected")


## The projectile simulation's damage sink: the only way a projectile changes health.
func _apply_projectile_damage(target: int, amount: int, source: int, damage_type: StringName) -> int:
	if not is_alive(target):
		return 0
	var applied := (units[target] as CombatUnit).health.apply_damage(amount, source, damage_type,
			DamageableComponent.DamageSource.PROJECTILE)
	damage_by_kind["projectile"] += applied
	return applied


## The area damage sink: every target of a blast, once each, in EntityId order.
func _apply_area_damage(target: int, amount: int, source: int, damage_type: StringName) -> int:
	if not is_alive(target):
		return 0
	var applied := (units[target] as CombatUnit).health.apply_damage(amount, source, damage_type,
			DamageableComponent.DamageSource.AREA)
	damage_by_kind["area"] += applied
	area_damage_by_target[target] = area_damage_by_target.get(target, 0) + applied
	return applied


## The bolt's handler, run by the bridge inside tick() for an accepted cast: energy damage to the target, a muzzle
## flash and a tracer.
func _cast_bolt(caster: int, _target_kind: int, target: int, _x: float, _y: float, _tick: int, _payload: Variant) -> Dictionary:
	if not is_alive(target):
		return {"ok": false, "reason": "target_dead", "payload": null}
	bolt_ticks.append(ticks)
	if fx != null:
		fx.on_attack(caster, target, true)
	damage_by_kind["ability"] += (units[target] as CombatUnit).health.apply_damage(BOLT_DAMAGE, caster, ENERGY,
			DamageableComponent.DamageSource.ABILITY)
	return {"ok": true, "reason": "", "payload": null}


func _on_combat_event(event: GameEvent) -> void:
	log_combat.append(event.name)
	if event.subject == target_id:
		if event.name == GameEvents.DAMAGE_ABSORBED:
			shield_absorbed += event.payload["amount"]
		elif event.name == GameEvents.SHIELD_BROKEN:
			shield_breaks += 1
		elif event.name == GameEvents.SHIELD_RESTORED:
			shield_restores += 1
	if event.name in [GameEvents.DAMAGE_APPLIED, GameEvents.DAMAGE_ABSORBED] and acquisition.has_unit(event.subject):
		# Return fire (#339): a stance unit that is hit takes its attacker when it has no target.
		acquisition.notify_attacked(event.subject, event.other)
	if event.name != GameEvents.ENTITY_DESTROYED or not units.has(event.subject):
		return
	var unit: CombatUnit = units[event.subject]
	unit.visual.visible = false
	# A wreck is no longer a target a click can pick.
	unit.disable_pick_body()
	# The wreck stays in the tree, so the SelectionManager would keep it: the fallen unit leaves the selection.
	if selection.is_selected(event.subject):
		var selected := selection.get_selected_ids()
		selected.erase(event.subject)
		selection.select_ids(selected)
	# A fallen member leaves its squad; the next live member leads.
	squads.notify_destroyed(event.subject)
	# The match checks the defeat conditions at the next commit, at the end of the step.
	match_rules.report_destroyed(event.subject)
	if event.subject == target_id and phase != Phase.DONE:
		phase = Phase.DONE
		scenario_completed.emit()



# Rows are damage types, columns armor classes (light, heavy, plasma). Half-up rounding, at least 1 damage.
# Plasma is the target's shield (#378): blades pass at full value, arrows at half, the energy bolt at double.
func _setup_damage_types() -> void:
	damage_types.DamageTypes = PackedStringArray([BLADE, KINETIC, ENERGY])
	damage_types.ArmorClasses = PackedStringArray([LIGHT, HEAVY, PLASMA])
	damage_types.Multipliers = PackedFloat32Array([
		1.0, 0.5, 1.0,   # blade: 5 -> 3 against heavy
		1.0, 0.75, 0.5,  # kinetic: 4 -> 3
		1.0, 1.5, 2.0,   # energy: 20 -> 30, and 40 against the shield
	])


func _setup_projectiles() -> void:
	_arrow.damage_type = KINETIC
	_arrow.motion = ProjectileData.Motion.TRAVELLING
	_arrow.speed = 12.0
	_arrow.hit_radius = 0.5
	_arrow.lifetime = 2.0
	_arrow.damage = 4
	# The shell arcs over the melee line and splashes: full damage at the target, none at the blast's edge.
	_shell.damage_type = KINETIC
	_shell.motion = ProjectileData.Motion.ARCING
	_shell.arc_height = 2.5
	_shell.speed = 8.0
	_shell.hit_radius = 0.5
	_shell.lifetime = 3.0
	_shell.damage = 8
	_shell.blast_radius = SHELL_RADIUS
	_shell.blast_falloff = ProjectileData.BlastFalloff.LINEAR
	var root: Node
	var factory: Callable
	if dimension == 3:
		root = Node3D.new()
		factory = ProjectileAdapter3D.factory()
	else:
		# The simulation works in world units; the 2D root maps them to pixels like GenreDemoView.
		var root_2d := Node2D.new()
		root_2d.position = GenreDemoView.ORIGIN_2D
		root_2d.scale = Vector2.ONE * GenreDemoView.SCALE_2D
		root = root_2d
		factory = func() -> IPresentationAdapter:
			var node := Node2D.new()
			var dot := Polygon2D.new()
			dot.polygon = PackedVector2Array([Vector2(-0.15, -0.15), Vector2(0.15, -0.15), Vector2(0.15, 0.15), Vector2(-0.15, 0.15)])
			dot.color = Color(1, 0.95, 0.5)
			node.add_child(dot)
			return ProjectileAdapter2D.new(node)
	add_child(root)
	_world_root = root
	presenter = ProjectilePresenter.new(projectiles, factory, root)
	projectiles.set_damage_sink(_apply_projectile_damage)
	projectiles.set_area_damage(area)
	area.set_damage_sink(_apply_area_damage)


# The effects read units by ID from `units` and place them at their ground position, half a unit up.
func _setup_fx() -> void:
	if not effects:
		return
	fx = CombatFx3D.new() if dimension == 3 else CombatFx2D.new()
	fx.combat_channel = combat_channel
	fx.destruction_scene = DESTRUCTION_3D if dimension == 3 else DESTRUCTION_2D
	fx.durations[CombatFxCore.Kind.DESTRUCTION] = DESTRUCTION_SECONDS
	_world_root.add_child(fx)
	fx.core.resolve = func(id: int) -> Object: return units.get(id)
	fx.core.position_of = func(unit: CombatUnit) -> Variant: return Vector3(unit.pos.x, 0.5, unit.pos.y)
	fx.bind_projectiles(presenter)
	# The bolt is hitscan: _cast_bolt plays a muzzle flash at the caster and a tracer to the target.


# A fallen unit throws a few grey chunks and leaves a scorch; the target, bigger red chunks and a crater. The
# marks sit under the effects and the projectiles, at the same ground positions as the effects.
func _setup_marks() -> void:
	unit_debris.count = 6
	unit_debris.size = 0.2
	unit_debris.speed = 4.0
	unit_debris.mark_size = 1.6
	target_debris.count = 12
	target_debris.size = 0.4
	target_debris.speed = 6.0
	# The target is a 3-unit box: its chunks start from its whole footprint and height, not from its centre.
	target_debris.spread = 1.5
	target_debris.start_height = 1.5
	target_debris.color = Color(0.55, 0.15, 0.12)
	var red := StandardMaterial3D.new()
	red.albedo_color = target_debris.color
	target_debris.material = red
	target_debris.mark_size = 4.0
	target_debris.mark_color = Color(0.05, 0.04, 0.03, 0.9)
	if not marks:
		return
	battlefield = BattlefieldMarks3D.new() if dimension == 3 else BattlefieldMarks2D.new()
	battlefield.combat_channel = combat_channel
	_world_root.add_child(battlefield)
	_world_root.move_child(battlefield, 0)
	battlefield.core.random_seed = 377
	battlefield.core.resolve = func(id: int) -> Object: return units.get(id)
	battlefield.core.position_of = func(unit: CombatUnit) -> Variant: return Vector3(unit.pos.x, 0.5, unit.pos.y)


# Blue (alliance 0) loses by elimination, red (alliance 1) when its headquarters falls. The banner is the only
# match UI: a centered text, no menus.
func _setup_match() -> void:
	var added := match_rules.add_team(BLUE, 0, {"type": "elimination"}) \
			and match_rules.add_team(RED, 1, {"type": "key_entity", "tag": HQ_TAG})
	assert(added, "match teams rejected")
	_banner.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_banner.grow_vertical = Control.GROW_DIRECTION_BOTH
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.add_theme_font_size_override("font_size", 48)


# One commit per step, after every death of the step was reported.
func _commit_match() -> void:
	match_rules.commit(ticks)
	for event: Dictionary in match_rules.drain_events():
		match_events.append(event)
		if event["type"] == "match_ended":
			match_text = "DRAW" if event["draw"] else ("VICTORY" if BLUE in event["winners"] else "DEFEAT")
	_banner.text = match_text


func _setup_bolt() -> void:
	# Entity-targeted at hostiles (target_rule 0), in range of the leader, 3 s of fixed steps between casts.
	var registered := abilities.register_ability({"id": "bolt", "target_kind": Command.ABILITY_TARGET_ENTITY,
		"target_rule": 0, "range": BOLT_RANGE, "cooldown_ticks": int(round(BOLT_COOLDOWN / STEP))}, _cast_bolt)
	assert(registered, "the bolt was not registered")
	var entry := CatalogEntry.new()
	entry.id = &"bolt"
	entry.display_name = "Bolt"
	entry.kind = CatalogEntry.Kind.ABILITY
	entry.hotkey = KEY_B
	entry.card_cell = Vector2i(0, 1)
	catalog.entries.append(entry)


## The command card's world (#415): a CommandManager for blue reading the selection's channel, and the card in
## the HUD at the bottom right. The card names and places the bolt from the HUD's catalog.
func _setup_commands() -> void:
	commands.team = BLUE
	commands.selection_events = selection_channel
	commands.order_events = orders_channel
	commands.abilities = abilities
	add_child(commands)
	command_card = (load(COMMAND_CARD_SCENE) as PackedScene).instantiate()
	command_card.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
	command_card.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	command_card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hud.add_child(command_card)
	hud.bind({"commands": commands, "abilities": abilities, "selection_channel": selection_channel,
		"describe_entity": describe_entity})


## What the command card knows of a unit (#415): its kind and, for blue, the four orders.
func describe_entity(id: int) -> Dictionary:
	if not units.has(id):
		return {}
	var unit: CombatUnit = units[id]
	return {"kind": unit.kind, "orders": UNIT_ORDERS} if unit.team == BLUE else {"kind": unit.kind}


## An order from the CommandManager (the card or a right click, #415): move and attack-move walk to the point
## (blue has no engagement on the way), stop and hold stand still, attack takes the clicked enemy. The next
## squad order (the scripted attack) replaces it.
func _on_unit_command(command: String, target: Variant, unit: CombatUnit) -> void:
	match command:
		"move", "attack_move":
			var plane: Vector2 = Vector2(target.x, target.z) if target is Vector3 else target
			unit.goal = GenreDemoView.to_ground(dimension, plane)
			unit.target = EntityId.INVALID
		"stop", "hold":
			unit.goal = unit.pos
			unit.target = EntityId.INVALID
		"attack":
			if target is CombatUnit:
				unit.target = (target as CombatUnit).entity_id


func _spawn(team: int, pos: Vector2, hp: int, reach: float, dmg: int, cooldown: float, color: Color,
		size := 0.9, armor := LIGHT, tags := PackedStringArray(), shielded := false) -> int:
	var unit := CombatUnit.new()
	var id := registry.register(unit)
	unit.setup(id, team, pos, hp, combat_channel, damage_types, armor)
	unit.on_command = _on_unit_command.bind(unit)
	unit.debris_profile = unit_debris
	if shielded:
		unit.add_shield(SHIELD_MAX, SHIELD_REGEN, SHIELD_DELAY, PLASMA)
	unit.mobile = team == BLUE
	unit.attack.configure(reach, dmg, cooldown, -1.0, TargetLayers.ALL, false)
	add_child(unit)
	unit.visual = GenreDemoView.marker(dimension, unit, color, size)
	unit.add_pick_body(dimension, size * (GenreDemoView.SCALE_2D if dimension == 2 else 1.0))
	GenreDemoView.place(dimension, unit.visual, pos)
	units[id] = unit
	var counted := match_rules.add_entity(id, team, tags)
	assert(counted, "match entity rejected")
	return id


# The selection panel (#413) at the bottom left, over blue's selection. The SelectionManager reads no input, so
# the panel's cards and Space change the selection.
func _make_hud() -> void:
	var icons := {SWORDSMAN: "melee_attack", ARCHER: "projectile_attack", MORTAR: "projectile_data",
		HEADQUARTERS: "building", GUARD: "shield", SENTRY: "unit"}
	for kind: StringName in [SWORDSMAN, ARCHER, MORTAR, HEADQUARTERS, GUARD, SENTRY]:
		var entry := CatalogEntry.new()
		entry.id = kind
		entry.display_name = String(kind).capitalize()
		entry.icon = load("res://addons/cohors/icons/%s.svg" % icons[kind])
		catalog.entries.append(entry)
	selection = SelectionManager.new()
	selection.team = BLUE
	selection.selection_events = selection_channel
	add_child(selection)
	selection.set_process_input(false)
	selection.set_process_unhandled_input(false)
	var layer := CanvasLayer.new()
	hud = HudContext.new()
	layer.add_child(hud)
	selection_panel = (load(SELECTION_PANEL_SCENE) as PackedScene).instantiate()
	selection_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 8)
	selection_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hud.add_child(selection_panel)
	add_child(layer)
	hud.bind({"selection": selection, "combat_channel": combat_channel, "orders_channel": orders_channel,
		"local_team": BLUE, "catalog": catalog,
		"kind_of": func(id: int) -> StringName: return (units[id] as CombatUnit).kind if units.has(id) else &""})


func _refresh() -> void:
	_label.text = "%s | Alpha %d (melee) | Bravo %d (ranged) | target %d hp, heavy armor, shield %d | bolt %s\ndamage: melee %d (blade x0.5), projectile %d (kinetic x0.75), ability %d (energy x1.5), shell splash %d | shield absorbed %d, broken %d, restored %d\nselection panel: click a card to select only it, Shift-click to remove it, Ctrl-click to select its kind; Space: select every blue unit" % [
		["forming up", "attacking", "target destroyed"][phase], alpha.get_size(), bravo.get_size(),
		health_of(target_id), shield_of(target_id), "ready" if bolt_cooldown() <= 0.0 else "%.1f s" % bolt_cooldown(),
		damage_by_kind["melee"], damage_by_kind["projectile"], damage_by_kind["ability"], damage_by_kind["area"],
		shield_absorbed, shield_breaks, shield_restores]
