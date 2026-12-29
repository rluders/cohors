extends GdUnitTestSuite
## #415: the HUD command card. CommandCardModel builds the selection's buttons from its three sources
## (orders, AbilityRuntimeBridge slots, Catalog production entries), merges mixed selections (shared actions
## plus the leading kind's abilities), places them by cell, reports hotkey conflicts, disables with a reason,
## and starts targeting for targeted actions; CommandCard draws it, stops the mouse, follows a theme swap and
## does nothing per frame.

const CARD_SCENE := "res://addons/cohors/ui/command_card/command_card.tscn"
const TEAM := 0
const FOOTMAN_A := 0x0000_0001_0000_0011
const FOOTMAN_B := 0x0000_0001_0000_0012
const ARCHER := 0x0000_0001_0000_0013
const BARRACKS := 0x0000_0001_0000_0021
const BARRACKS_2 := 0x0000_0001_0000_0022
const UNIT_ORDERS: Array[StringName] = [Command.MOVE, Command.STOP, Command.HOLD, Command.ATTACK_MOVE]

var economy: EconomyModule
var population: PopulationModule
var abilities: AbilityRuntimeBridge
var requirements: RequirementModule
var selection_channel: EventChannel
var combat_channel: EventChannel
var entity_channel: EventChannel
var commands: CommandManager
var catalog: Catalog
var stock := -1
var kinds := {} # entity id -> kind
var producers := {} # entity id -> ProductionComponent
var unlocked: Array = []
var casts: Array = []


class Host extends Node:
	var entity_id: int = EntityId.INVALID


func _cast(owner: int, kind: int, target: int, _x: float, _y: float, _tick: int, _payload: Variant) -> Dictionary:
	casts.append([owner, kind, target])
	return {"ok": true, "reason": "", "payload": null}


func before_test() -> void:
	casts.clear()
	unlocked = []
	economy = EconomyModule.new()
	stock = economy.create_team_stock(TEAM, -1)
	economy.deposit(stock, "gold", 100)
	population = PopulationModule.new()
	population.add(EntityId.pack(99, 1), TEAM, 10, 0)
	abilities = AbilityRuntimeBridge.new()
	abilities.set_target_states(PackedInt64Array([FOOTMAN_A, FOOTMAN_B, ARCHER]),
		PackedFloat32Array([0, 0, 0, TEAM, 1, TargetLayers.GROUND, 1, 0, 0, TEAM, 1, TargetLayers.GROUND, 2, 0, 0, TEAM, 1, TargetLayers.GROUND]))
	abilities.register_ability({"id": "charge", "target_kind": 0, "cooldown_ticks": 4}, _cast)
	abilities.register_ability({"id": "volley", "target_kind": 3, "range": 20.0, "max_charges": 2, "charge_recharge_ticks": 10}, _cast)
	abilities.register_ability({"id": "aura", "target_kind": 0, "passive": true}, _cast)
	for footman in [FOOTMAN_A, FOOTMAN_B]:
		abilities.grant(footman, "charge")
		abilities.grant(footman, "aura")
	abilities.grant(ARCHER, "volley")
	selection_channel = _channel(&"selection")
	combat_channel = _channel(&"combat")
	entity_channel = _channel(&"entity")
	commands = auto_free(CommandManager.new())
	commands.selection_events = selection_channel
	commands.abilities = abilities
	add_child(commands)
	commands.set_process(false)  # the test reads the queue; nothing dispatches it
	catalog = _catalog()
	requirements = RequirementModule.new()
	catalog.register_requirements(requirements)
	kinds = {FOOTMAN_A: &"footman", FOOTMAN_B: &"footman", ARCHER: &"archer", BARRACKS: &"barracks", BARRACKS_2: &"barracks"}
	producers = {}


func _channel(domain: StringName) -> EventChannel:
	var channel := EventChannel.new()
	channel.domain = domain
	channel.warn_without_listeners = false
	return channel


func _entry(id: StringName, kind: CatalogEntry.Kind, cost: int, hotkey: Key, made_by: Array[StringName], cell := Vector2i(-1, -1)) -> CatalogEntry:
	var entry := CatalogEntry.new()
	entry.id = id
	entry.display_name = String(id).capitalize()
	entry.kind = kind
	var price: Dictionary[String, int] = {}
	if cost > 0:
		price["gold"] = cost
	entry.cost = price
	entry.time = 2.0
	entry.population = 1 if kind == CatalogEntry.Kind.UNIT else 0
	entry.hotkey = hotkey
	entry.producer_kinds = made_by
	entry.card_cell = cell
	if kind == CatalogEntry.Kind.UNIT or kind == CatalogEntry.Kind.BUILDING:
		entry.scene = PackedScene.new()
	return entry


func _catalog() -> Catalog:
	var made: Catalog = Catalog.new()
	var footman := _entry(&"footman", CatalogEntry.Kind.UNIT, 40, KEY_Q, [&"barracks"] as Array[StringName], Vector2i(0, 0))
	var knight := _entry(&"knight", CatalogEntry.Kind.UNIT, 80, KEY_W, [&"barracks"] as Array[StringName], Vector2i(1, 0))
	knight.requires = [&"forge"] as Array[StringName]
	var armor := _entry(&"plate_armor", CatalogEntry.Kind.UPGRADE, 30, KEY_R, [&"barracks"] as Array[StringName])
	var forge := _entry(&"forge", CatalogEntry.Kind.BUILDING, 50, KEY_F, [&"worker"] as Array[StringName])
	var charge := _entry(&"charge", CatalogEntry.Kind.ABILITY, 0, KEY_C, [] as Array[StringName], Vector2i(4, 1))
	charge.display_name = "Charge!"
	made.entries = [footman, knight, armor, forge, charge] as Array[CatalogEntry]
	return made


func _describe(id: int) -> Dictionary:
	if producers.has(id):
		return {"kind": kinds[id], "producer": producers[id]}
	if kinds.has(id):
		return {"kind": kinds[id], "orders": UNIT_ORDERS}
	return {}


func _context() -> HudContext:
	var hud: HudContext = auto_free(HudContext.new())
	hud.bind({"commands": commands, "economy": economy, "population": population, "abilities": abilities,
		"requirements": requirements, "selection_channel": selection_channel, "combat_channel": combat_channel,
		"entity_channel": entity_channel, "local_team": TEAM, "describe_entity": _describe,
		"requirement_context": func(_team: int) -> Dictionary: return {"unlocked": unlocked}})
	return hud


func _model(hud: HudContext = null) -> CommandCardModel:
	var model := CommandCardModel.new()
	assert_bool(model.bind(hud if hud != null else _context(), catalog)).is_true()
	return model


func _select(ids: Array[int]) -> void:
	selection_channel.emit(GameEvent.create(GameEvents.SELECTION_CHANGED, EntityId.INVALID, EntityId.INVALID, null, {"selected": ids}))


func _producer(id: int) -> ProductionComponent:
	var host: Host = auto_free(Host.new())
	host.entity_id = id
	var production := ProductionComponent.new()
	production.producer_kind = &"barracks"
	production.max_queue_size = 2
	host.add_child(production)
	production.owner = host
	add_child(host)
	production.auto_step = false
	production.use_population(population, TEAM)
	production.use_economy(economy, stock)
	producers[id] = production
	return production


func _ids(model: CommandCardModel) -> Array:
	var ids := []
	for i in model.button_count():
		ids.append(String(model.get_button(i).id))
	return ids


# --- orders ---------------------------------------------------------------------------------------------

func test_orders_fill_the_top_row_with_their_hotkeys() -> void:
	var model := _model()
	_select([FOOTMAN_A] as Array[int])
	assert_array(_ids(model).slice(0, 4)).is_equal(["move", "stop", "hold", "attack_move"])
	for i in 4:
		assert_that(model.get_button(i).cell).is_equal(Vector2i(i, 0))
		assert_bool(model.get_button(i).enabled).is_true()
	assert_int(model.get_button(0).hotkey).is_equal(KEY_M)
	assert_int(model.get_button(3).hotkey).is_equal(KEY_A)
	assert_bool(model.get_button(0).targeted).is_true()
	assert_bool(model.get_button(1).targeted).is_false()
	assert_str(model.get_button(3).get_tooltip()).is_equal("Attack-move (A)")


func test_targeted_orders_start_targeting_and_the_others_act_at_once() -> void:
	var model := _model()
	_select([FOOTMAN_A, FOOTMAN_B] as Array[int])
	assert_bool(model.press(model.index_of(Command.MOVE))).is_true()
	assert_str(String(commands.get_targeting_type())).is_equal(String(Command.MOVE))
	assert_bool(model.press_hotkey(KEY_A)).is_true()
	assert_str(String(commands.get_targeting_type())).is_equal(String(Command.ATTACK_MOVE))
	commands.cancel_targeting()
	assert_bool(model.press_hotkey(KEY_S)).is_true()
	assert_bool(model.press_hotkey(KEY_H)).is_true()
	assert_bool(commands.is_targeting()).is_false()
	assert_int(commands.queue.size()).is_equal(2)
	var stop := commands.queue.peek()
	assert_str(String(stop.type)).is_equal(String(Command.STOP))
	assert_array(stop.recipients).is_equal([FOOTMAN_A, FOOTMAN_B])
	assert_bool(model.press_hotkey(KEY_Z)).override_failure_message("no button has Z").is_false()


func test_custom_order_definitions_set_the_cell_and_hotkey() -> void:
	var model := CommandCardModel.new()
	var hold := CommandCardOrder.create(Command.HOLD, "Hold fire", KEY_G, Vector2i(4, 2))
	model.bind(_context(), catalog, [hold] as Array[CommandCardOrder])
	_select([FOOTMAN_A] as Array[int])
	var button := model.get_button_at(Vector2i(4, 2))
	assert_str(String(button.id)).is_equal("hold")
	assert_str(button.label).is_equal("Hold fire")
	assert_int(model.index_of(Command.MOVE)).is_equal(-1)
	assert_bool(model.press_hotkey(KEY_G)).is_true()


# --- abilities ------------------------------------------------------------------------------------------

func test_abilities_come_from_the_slots_with_cooldown_and_charges() -> void:
	var model := _model()
	_select([ARCHER] as Array[int])
	var volley := model.get_button(model.index_of(&"volley"))
	# No catalog entry: the id names it and it goes to the first free cell of the ability row.
	assert_str(volley.label).is_equal("Volley")
	assert_that(volley.cell).is_equal(Vector2i(0, 1))
	assert_int(volley.charges).is_equal(2)
	assert_bool(volley.targeted).is_true()
	# A point ability starts ability targeting for its caster's slot.
	assert_bool(model.press(model.index_of(&"volley"))).is_true()
	assert_str(String(commands.get_targeting_type())).is_equal(String(Command.ABILITY))
	commands.cancel_targeting()
	# Two casts use both charges: the button shows 0 and is disabled with the reason.
	var changed: Array[int] = []
	model.button_changed.connect(func(index: int) -> void: changed.append(index))
	for tick in [1, 2]:
		abilities.submit(ARCHER, 0, 3, EntityId.INVALID, 3.0, 0.0)
		abilities.tick(tick)
	assert_int(volley.charges).is_equal(0)
	assert_bool(volley.enabled).is_false()
	assert_str(volley.reason).is_equal("No charges left")
	assert_array(changed).contains([model.index_of(&"volley")])


func test_an_instant_ability_submits_and_sweeps_its_cooldown() -> void:
	var model := _model()
	_select([FOOTMAN_A] as Array[int])
	var index := model.index_of(&"charge")
	var charge := model.get_button(index)
	# Its catalog entry names it and places it; the passive aura gets no button.
	assert_str(charge.label).is_equal("Charge!")
	assert_that(charge.cell).is_equal(Vector2i(4, 1))
	assert_int(model.index_of(&"aura")).is_equal(-1)
	assert_int(charge.charges).is_equal(-1)
	assert_bool(charge.targeted).is_false()
	assert_bool(model.press_hotkey(KEY_C)).is_true()
	abilities.tick(1)
	assert_array(casts).is_equal([[FOOTMAN_A, 0, EntityId.INVALID]])
	assert_float(charge.cooldown).is_equal(1.0)
	assert_bool(charge.enabled).is_false()
	assert_str(charge.reason).is_equal("Cooling down")
	abilities.tick(2)
	assert_float(charge.cooldown).is_equal(0.75)
	for tick in range(3, 6):
		abilities.tick(tick)
	assert_float(charge.cooldown).is_equal(0.0)
	assert_bool(charge.enabled).is_true()


func test_a_cooling_caster_hands_the_ability_to_a_ready_one() -> void:
	var model := _model()
	_select([FOOTMAN_A, FOOTMAN_B] as Array[int])
	var charge := model.get_button(model.index_of(&"charge"))
	model.press(model.index_of(&"charge"))
	abilities.tick(1)
	# FOOTMAN_A cools down; FOOTMAN_B is ready, so the button stays enabled and casts with it.
	assert_bool(charge.enabled).is_true()
	model.press(model.index_of(&"charge"))
	abilities.tick(2)
	assert_array(casts).is_equal([[FOOTMAN_A, 0, EntityId.INVALID], [FOOTMAN_B, 0, EntityId.INVALID]])
	assert_bool(charge.enabled).is_false()


## A caster in the middle of a cast is busy: the button casts with an idle one, then says "Casting".
func test_a_casting_caster_hands_the_ability_to_an_idle_one() -> void:
	abilities.register_ability({"id": "rally", "target_kind": 0, "cast_ticks": 3}, _cast)
	for footman in [FOOTMAN_A, FOOTMAN_B]:
		abilities.grant(footman, "rally")
	var model := _model()
	_select([FOOTMAN_A, FOOTMAN_B] as Array[int])
	var rally := model.get_button(model.index_of(&"rally"))
	assert_bool(model.press(model.index_of(&"rally"))).is_true()
	abilities.tick(1)
	assert_bool(abilities.is_casting(FOOTMAN_A)).is_true()
	assert_bool(rally.enabled).is_true()
	assert_bool(model.press(model.index_of(&"rally"))).is_true()
	abilities.tick(2)
	var outcomes: Array = abilities.drain_results().map(func(r: Dictionary) -> String: return r["outcome"])
	assert_array(outcomes).not_contains(["Busy"])
	assert_bool(abilities.is_casting(FOOTMAN_B)).is_true()
	assert_bool(rally.enabled).is_false()
	assert_str(rally.reason).is_equal("Casting")


# --- production -----------------------------------------------------------------------------------------

func test_production_lists_the_producer_kinds_entries_at_their_cells() -> void:
	_producer(BARRACKS)
	var model := _model()
	_select([BARRACKS] as Array[int])
	# The worker's forge and the ability entry are not barracks items; a producer takes no orders.
	assert_array(_ids(model)).is_equal(["footman", "knight", "plate_armor"])
	assert_that(model.get_button(0).cell).is_equal(Vector2i(0, 0))
	assert_that(model.get_button(1).cell).is_equal(Vector2i(1, 0))
	assert_that(model.get_button(2).cell).override_failure_message("no cell: the production row").is_equal(Vector2i(0, 2))
	assert_str(model.get_button(0).get_tooltip()).is_equal("Footman (Q)\n40 gold, 1 population\n2 s")


func test_pressing_an_item_queues_it_on_the_least_busy_producer() -> void:
	var first := _producer(BARRACKS)
	var second := _producer(BARRACKS_2)
	var model := _model()
	_select([BARRACKS, BARRACKS_2] as Array[int])
	assert_bool(model.press_hotkey(KEY_Q)).is_true()
	assert_bool(model.press_hotkey(KEY_Q)).is_true()
	assert_int(first.get_count()).is_equal(1)
	assert_int(second.get_count()).is_equal(1)
	assert_int(economy.stock_amount(stock, "gold")).is_equal(20)
	# An upgrade is a request_item charged with the entry's cost.
	economy.deposit(stock, "gold", 100)
	assert_bool(model.press_hotkey(KEY_R)).is_true()
	assert_str(String(first.get_item(1))).is_equal("plate_armor")
	assert_int(economy.stock_amount(stock, "gold")).is_equal(90)


func test_disabled_reasons_requirement_resources_population_and_a_full_queue() -> void:
	var production := _producer(BARRACKS)
	var model := _model()
	_select([BARRACKS] as Array[int])
	var footman := model.get_button(model.index_of(&"footman"))
	var knight := model.get_button(model.index_of(&"knight"))
	# The knight requires the forge (RequirementModule.explain names it).
	assert_bool(knight.enabled).is_false()
	assert_str(knight.reason).is_equal("Requires Forge")
	assert_str(knight.get_tooltip()).ends_with("Requires Forge")
	assert_bool(model.press(model.index_of(&"knight"))).is_false()
	unlocked = ["forge"]
	model.refresh()
	knight = model.get_button(model.index_of(&"knight"))
	assert_bool(knight.enabled).is_true()
	# Not enough gold: the stock change updates the button.
	economy.withdraw(stock, "gold", 70)
	footman = model.get_button(model.index_of(&"footman"))
	assert_bool(footman.enabled).is_false()
	assert_str(footman.reason).is_equal("Not enough gold: 40 needed, 30 in stock")
	economy.deposit(stock, "gold", 170)
	assert_bool(footman.enabled).is_true()
	# Population: the capacity is used up.
	population.add(EntityId.pack(98, 1), TEAM, 0, 10)
	assert_bool(footman.enabled).is_false()
	assert_str(footman.reason).is_equal("Not enough population: 1 needed, 0 free")
	population.remove(EntityId.pack(98, 1))
	assert_bool(footman.enabled).is_true()
	# A full queue (two items): the producer's signals update it.
	model.press(model.index_of(&"footman"))
	model.press(model.index_of(&"footman"))
	assert_bool(production.is_full()).is_true()
	assert_bool(footman.enabled).is_false()
	assert_str(footman.reason).is_equal("Queue full")
	production.cancel(1)
	assert_bool(footman.enabled).is_true()


## A queue dropped by use_population() sends only queue_reset: "Queue full" goes with it.
func test_a_reset_queue_enables_its_items_again() -> void:
	var production := _producer(BARRACKS)
	# No economy or population in the context: queue_reset is the only signal the card sees.
	var hud: HudContext = auto_free(HudContext.new())
	hud.bind({"selection_channel": selection_channel, "describe_entity": _describe, "local_team": TEAM})
	var model := _model(hud)
	_select([BARRACKS] as Array[int])
	var footman := model.get_button(model.index_of(&"footman"))
	model.press(model.index_of(&"footman"))
	model.press(model.index_of(&"footman"))
	assert_str(footman.reason).is_equal("Queue full")
	production.use_population(population, TEAM)
	assert_int(production.get_count()).is_equal(0)
	assert_bool(footman.enabled).is_true()


# --- mixed selections, cells and hotkeys ----------------------------------------------------------------

func test_a_mixed_selection_shows_shared_orders_and_the_leading_kinds_abilities() -> void:
	var model := _model()
	_select([ARCHER, FOOTMAN_A, FOOTMAN_B] as Array[int])
	assert_str(String(model.get_leading_kind())).is_equal("footman")
	assert_array(_ids(model)).is_equal(["move", "stop", "hold", "attack_move", "charge"])
	# Two footmen and two archers: as numerous, the kind selected first leads.
	abilities.set_target_states(PackedInt64Array([FOOTMAN_A, ARCHER, 0x0000_0001_0000_0014]),
		PackedFloat32Array([0, 0, 0, TEAM, 1, 0, 2, 0, 0, TEAM, 1, 0, 3, 0, 0, TEAM, 1, 0]))
	kinds[0x0000_0001_0000_0014] = &"archer"
	_select([ARCHER, FOOTMAN_A, FOOTMAN_B, 0x0000_0001_0000_0014] as Array[int])
	assert_str(String(model.get_leading_kind())).is_equal("archer")
	assert_array(_ids(model)).is_equal(["move", "stop", "hold", "attack_move", "volley"])
	# A unit and a producer share no order, and not every entity is a producer: only the leader's abilities.
	_producer(BARRACKS)
	_select([BARRACKS, FOOTMAN_A] as Array[int])
	assert_array(_ids(model)).is_empty()
	_select([FOOTMAN_A, FOOTMAN_B, BARRACKS] as Array[int])
	assert_array(_ids(model)).is_equal(["charge"])


func test_a_cell_or_hotkey_used_twice_is_a_conflict_that_warns_once() -> void:
	var clash := _entry(&"archer", CatalogEntry.Kind.UNIT, 10, KEY_Q, [&"barracks"] as Array[StringName], Vector2i(0, 0))
	catalog.entries.append(clash)
	_producer(BARRACKS)
	var model := _model()
	_select([BARRACKS] as Array[int])
	# The second entry at (0, 0) moves to the first free cell of the production row.
	assert_that(model.get_button(model.index_of(&"archer")).cell).is_equal(Vector2i(1, 2))
	var conflicts := model.get_conflicts()
	assert_int(conflicts.size()).is_equal(2)
	assert_str(conflicts[0]).contains("Archer").contains("(0, 0)").contains("Footman")
	assert_str(conflicts[1]).contains("hotkey Q").contains("Footman").contains("Archer")
	# The first button with the key wins it.
	assert_int(model.index_of_hotkey(KEY_Q)).is_equal(model.index_of(&"footman"))
	model.refresh()
	assert_int(model.warnings.size()).is_equal(2)
	# Catalog validation reports the same clash for the barracks card.
	var problems := catalog.get_warnings()
	assert_bool(Array(problems).any(func(w: String) -> bool: return w.contains("hotkey Q") and w.contains("barracks"))).is_true()
	assert_bool(Array(problems).any(func(w: String) -> bool: return w.contains("cell (0, 0)"))).is_true()


func test_a_card_too_small_leaves_buttons_out_and_says_so() -> void:
	var model := CommandCardModel.new()
	model.bind(_context(), catalog, [] as Array[CommandCardOrder], 2, 1)
	_select([FOOTMAN_A] as Array[int])
	assert_array(_ids(model)).is_equal(["move", "stop"])
	assert_bool(Array(model.get_conflicts()).any(func(w: String) -> bool: return w.contains("Hold") and w.contains("no free cell"))).is_true()


# --- entities that leave and missing modules ------------------------------------------------------------

func test_a_destroyed_or_despawned_entity_leaves_the_card() -> void:
	var model := _model()
	_select([ARCHER, FOOTMAN_A] as Array[int])
	combat_channel.emit(GameEvent.create(GameEvents.ENTITY_DESTROYED, ARCHER))
	assert_array(model.get_selection()).is_equal([FOOTMAN_A])
	assert_int(model.index_of(&"charge")).is_not_equal(-1)
	entity_channel.emit(GameEvent.create(GameEvents.ENTITY_DESPAWNED, FOOTMAN_A))
	assert_int(model.button_count()).is_equal(0)


func test_a_producer_freed_while_shown_empties_the_card_and_keeps_no_connection() -> void:
	var production := _producer(BARRACKS)
	var model := _model()
	_select([BARRACKS] as Array[int])
	assert_int(model.button_count()).is_equal(3)
	assert_int(production.production_queued.get_connections().size()).is_equal(1)
	var host := production.get_parent()
	host.free()
	assert_int(model.button_count()).is_equal(0)
	assert_array(model.get_selection()).is_empty()
	# A stock change after it went reads no freed producer.
	economy.deposit(stock, "gold", 5)
	assert_int(model.button_count()).is_equal(0)


## A producer in a mixed selection is followed too: when it leaves the tree it leaves the card.
func test_a_producer_in_a_mixed_selection_leaves_the_card_with_its_node() -> void:
	var production := _producer(BARRACKS)
	var model := _model()
	_select([BARRACKS, FOOTMAN_A] as Array[int])
	assert_int(model.index_of(&"footman")).override_failure_message("no production in a mixed selection").is_equal(-1)
	production.get_parent().free()
	assert_array(model.get_selection()).is_equal([FOOTMAN_A])
	assert_int(model.index_of(&"move")).is_not_equal(-1)


func test_release_disconnects_every_source() -> void:
	var production := _producer(BARRACKS)
	var stock_listeners := economy.stock_changed.get_connections().size()
	var tick_listeners := abilities.ticked.get_connections().size()
	var model := _model()
	_select([BARRACKS] as Array[int])
	assert_int(economy.stock_changed.get_connections().size()).is_equal(stock_listeners + 1)
	model.release()
	assert_int(selection_channel.subscriber_count()).is_equal(1) # the CommandManager's own
	assert_int(combat_channel.subscriber_count()).is_equal(0)
	assert_int(production.production_queued.get_connections().size()).is_equal(0)
	assert_int(economy.stock_changed.get_connections().size()).is_equal(stock_listeners)
	assert_int(abilities.ticked.get_connections().size()).is_equal(tick_listeners)


func test_a_context_without_commands_warns_and_shows_what_it_can() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	hud.bind({"abilities": abilities, "describe_entity": _describe})
	var model := CommandCardModel.new()
	assert_bool(model.bind(hud, catalog)).is_false()
	assert_int(hud.warnings.size()).is_equal(1)
	assert_str(hud.warnings[0]).contains("CommandCard").contains("selection_channel")
	# Units take orders, but there is no CommandManager to issue them: one warning, the abilities still work.
	model.set_selection([FOOTMAN_A] as Array[int])
	model.set_selection([FOOTMAN_A, FOOTMAN_B] as Array[int])
	assert_int(hud.warnings.size()).is_equal(2)
	assert_str(hud.warnings[1]).contains("CommandCard").contains("commands")
	assert_array(_ids(model)).is_equal(["charge"])
	assert_bool(model.press(0)).is_true()
	# A point-targeted ability needs a CommandManager to aim: no button that would do nothing.
	model.set_selection([ARCHER] as Array[int])
	assert_int(model.button_count()).is_equal(0)
	assert_int(hud.warnings.size()).is_equal(2)


# --- the widget -----------------------------------------------------------------------------------------

func _card(hud: HudContext) -> CommandCard:
	var card: CommandCard = (load(CARD_SCENE) as PackedScene).instantiate()
	card.catalog = catalog
	hud.add_child(card)
	if not hud.is_inside_tree():
		add_child(hud)
	return card


func test_the_card_draws_a_fixed_grid_and_presses_through_clicks_and_keys() -> void:
	var card := _card(_context())
	assert_int(card.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	assert_int((card.get_node(^"Grid") as GridContainer).get_child_count()).is_equal(15)
	_select([FOOTMAN_A] as Array[int])
	var stop := card.get_cell_button(Vector2i(1, 0))
	assert_bool(stop.visible).is_true()
	assert_str(stop.text).is_equal("Stop")
	assert_str((stop.get_node(^"Hotkey") as Label).text).is_equal("S")
	assert_bool(card.get_cell_button(Vector2i(0, 2)).visible).override_failure_message("an empty cell").is_false()
	stop.pressed.emit()
	assert_str(String(commands.queue.peek().type)).is_equal(String(Command.STOP))
	var key := InputEventKey.new()
	key.keycode = KEY_M
	key.pressed = true
	card._shortcut_input(key)
	assert_str(String(commands.get_targeting_type())).is_equal(String(Command.MOVE))
	commands.cancel_targeting()
	# The cooldown sweep and the disabled tooltip follow the ability ticks.
	var charge := card.get_cell_button(Vector2i(4, 1))
	charge.pressed.emit()
	abilities.tick(1)
	assert_bool(charge.disabled).is_true()
	assert_bool((charge.get_node(^"Cooldown") as ProgressBar).visible).is_true()
	assert_float((charge.get_node(^"Cooldown") as ProgressBar).value).is_equal(1.0)
	assert_str(charge.tooltip_text).is_equal("Charge! (C)\nCooling down")
	assert_str(String(charge.theme_type_variation)).is_equal("HudCommandButton")


## A new shape with as many cells (5 x 3 to 3 x 5): the grid takes the new column count.
func test_a_new_card_shape_reshapes_the_grid() -> void:
	var card := _card(_context())
	card.columns = 3
	card.rows = 5
	card.rebind()
	assert_int((card.get_node(^"Grid") as GridContainer).columns).is_equal(3)
	_select([FOOTMAN_A] as Array[int])
	var grid := card.get_node(^"Grid") as GridContainer
	assert_object(card.get_cell(Vector2i(0, 1))).is_same(grid.get_child(3))


func test_a_bind_later_in_the_frame_gives_no_warning() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	var card := _card(hud)
	hud.bind({"commands": commands, "selection_channel": selection_channel, "abilities": abilities, "describe_entity": _describe})
	await get_tree().process_frame
	assert_array(Array(hud.warnings)).is_empty()
	_select([FOOTMAN_A] as Array[int])
	assert_str(card.get_cell_button(Vector2i(0, 0)).text).is_equal("Move")


func test_a_theme_swap_keeps_the_state() -> void:
	var hud := _context()
	var card := _card(hud)
	_select([FOOTMAN_A] as Array[int])
	var move := card.get_cell_button(Vector2i(0, 0))
	var shown := [move.text, move.tooltip_text, move.disabled, move.visible]
	var other := Theme.new()
	other.set_color(&"font_color", &"Button", Color.RED)
	hud.theme = other
	await get_tree().process_frame
	assert_array([move.text, move.tooltip_text, move.disabled, move.visible]).is_equal(shown)
	assert_that(move.get_theme_color(&"font_color")).is_equal(Color.RED)


func test_a_producer_destroyed_while_the_card_shows_it_clears_the_card() -> void:
	var production := _producer(BARRACKS)
	var card := _card(_context())
	_select([BARRACKS] as Array[int])
	assert_str(card.get_cell_button(Vector2i(0, 0)).text).is_equal("Footman")
	production.get_parent().queue_free()
	await get_tree().process_frame
	assert_bool(card.get_cell_button(Vector2i(0, 0)).visible).is_false()
	assert_bool(card.get_cell_button(Vector2i(0, 2)).visible).is_false()


## The card does no work per frame and allocates no objects to show an ability tick or a stock change.
func test_no_per_frame_work_or_allocation() -> void:
	_producer(BARRACKS)
	var card := _card(_context())
	_select([FOOTMAN_A] as Array[int])
	await get_tree().process_frame
	assert_bool(card.is_processing()).is_false()
	assert_bool(card.is_physics_processing()).is_false()
	card.get_cell_button(Vector2i(4, 1)).pressed.emit()
	abilities.tick(1)
	for i in 30:
		await get_tree().process_frame
	var objects := Performance.get_monitor(Performance.OBJECT_COUNT)
	var nodes := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	for tick in range(2, 202):
		abilities.tick(tick)
		economy.deposit(stock, "gold", 1)
	assert_float(Performance.get_monitor(Performance.OBJECT_COUNT)).is_less_equal(objects)
	assert_float(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)).is_equal(nodes)
