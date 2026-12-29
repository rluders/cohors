extends GdUnitTestSuite
## #412: the HUD resource bar. ResourceBarModel follows the team stock and population through
## stock_changed, population_changed and the production channel, without rendering; ResourceBar draws it,
## stops the mouse, does nothing per frame and keeps its state through a theme swap.

const BAR_SCENE := "res://addons/cohors/ui/resource_bar/resource_bar.tscn"
const TEAM := 1
const PRODUCER := 0x0000_0001_0000_0007 # EntityId.pack(7, 1)

var economy: EconomyModule
var population: PopulationModule
var channel: EventChannel
var stock := -1


class Host extends Node:
	var entity_id: int = EntityId.pack(5, 1)


func before_test() -> void:
	economy = EconomyModule.new()
	population = PopulationModule.new()
	channel = EventChannel.new()
	channel.domain = &"production"
	channel.warn_without_listeners = false
	stock = economy.create_team_stock(TEAM, -1)
	economy.deposit(stock, "gold", 50)


func _context() -> HudContext:
	var hud: HudContext = auto_free(HudContext.new())
	hud.bind({"economy": economy, "population": population, "production_channel": channel, "local_team": TEAM})
	return hud


func _model(types := PackedStringArray(["gold", "wood"])) -> ResourceBarModel:
	var model := ResourceBarModel.new()
	assert_bool(model.bind(_context(), types)).is_true()
	return model


func _producer_event(event_name: StringName, producer := PRODUCER, data := {}) -> void:
	var payload := data.duplicate()
	payload["kind"] = "unit"
	channel.emit(GameEvent.create(event_name, producer, EntityId.INVALID, null, payload))


func test_bind_reads_the_team_stock_once_and_lists_the_configured_types_first() -> void:
	population.add(EntityId.pack(40, 1), TEAM, 10, 0)
	population.add(EntityId.pack(41, 1), TEAM, 0, 3)
	var model := _model()
	assert_int(model.item_count()).is_equal(2)
	assert_str(model.get_type(0)).is_equal("gold")
	assert_int(model.get_amount(0)).is_equal(50)
	assert_str(model.get_amount_text(0)).is_equal("50")
	assert_str(model.get_type(1)).is_equal("wood")
	assert_int(model.get_amount(1)).is_equal(0)
	assert_int(model.get_capacity()).is_equal(-1)
	assert_bool(model.has_population()).is_true()
	assert_str(model.get_population_text()).is_equal("3 / 10")
	assert_bool(model.is_population_blocked()).is_false()


func test_stock_changed_updates_one_item_and_ignores_other_stocks() -> void:
	var model := _model()
	var changed: Array[int] = []
	model.item_changed.connect(func(index: int) -> void: changed.append(index))
	var other := economy.create_team_stock(TEAM + 1, -1)
	economy.deposit(other, "wood", 30)
	economy.deposit(economy.create_stock(-1), "wood", 30)
	assert_array(changed).is_empty()
	assert_int(model.get_amount(1)).is_equal(0)
	economy.deposit(stock, "wood", 30)
	economy.withdraw(stock, "gold", 20)
	assert_array(changed).is_equal([1, 0])
	assert_int(model.get_amount(1)).is_equal(30)
	assert_int(model.get_amount(0)).is_equal(30)
	# A withdrawal of a type the stock lacks changes nothing and signals nothing.
	economy.withdraw(stock, "stone", 5)
	assert_array(changed).is_equal([1, 0])


func test_a_type_the_stock_gains_joins_the_end_and_capacity_shows_with_the_amount() -> void:
	var model := _model(PackedStringArray(["gold"]))
	var rebuilt := [0]
	model.items_changed.connect(func() -> void: rebuilt[0] += 1)
	economy.deposit(stock, "stone", 5)
	assert_int(rebuilt[0]).is_equal(1)
	assert_int(model.item_count()).is_equal(2)
	assert_int(model.index_of("stone")).is_equal(1)
	assert_int(model.get_amount(1)).is_equal(5)
	# The capacity is shown on every item.
	economy.set_stock_capacity(stock, 200)
	economy.deposit(stock, "gold", 1)
	assert_int(model.get_capacity()).is_equal(200)
	assert_str(model.get_amount_text(0)).is_equal("51 / 200")
	assert_str(model.get_amount_text(1)).is_equal("5 / 200")
	assert_int(rebuilt[0]).is_equal(2)


func test_a_capacity_change_shows_at_once_before_any_delivery() -> void:
	# #493: a Depot finished, the limit went from 1000 to 2000 and the bar still read "50 / 1000".
	economy.set_stock_capacity(stock, 1000)
	var model := _model()
	var rebuilt := [0]
	model.items_changed.connect(func() -> void: rebuilt[0] += 1)
	assert_str(model.get_amount_text(0)).is_equal("50 / 1000")
	economy.set_stock_capacity(stock, 2000)
	assert_int(model.get_capacity()).is_equal(2000)
	assert_str(model.get_amount_text(0)).is_equal("50 / 2000")
	assert_str(model.get_amount_text(1)).is_equal("0 / 2000")
	assert_int(rebuilt[0]).is_equal(1)
	# The same value, another team's stock and removing the limit.
	economy.set_stock_capacity(stock, 2000)
	economy.set_stock_capacity(economy.create_team_stock(TEAM + 1, 10), 20)
	assert_int(rebuilt[0]).is_equal(1)
	economy.set_stock_capacity(stock, 2147483647)
	assert_int(model.get_capacity()).is_equal(-1)
	assert_str(model.get_amount_text(0)).is_equal("50")
	assert_int(rebuilt[0]).is_equal(2)
	# After release() the model is disconnected and keeps the last capacity it showed.
	economy.set_stock_capacity(stock, 300)
	assert_int(rebuilt[0]).is_equal(3)
	var connected := economy.stock_capacity_changed.get_connections().size()
	model.release()
	assert_int(economy.stock_capacity_changed.get_connections().size()).is_equal(connected - 1)
	economy.set_stock_capacity(stock, 500)
	assert_int(model.get_capacity()).is_equal(300)
	assert_int(rebuilt[0]).is_equal(3)


func test_a_capacity_set_again_while_the_signal_is_delivered_shows_the_last_value() -> void:
	var model := _model()
	# Connected after the model: it changes the capacity again while the first change is delivered, so the
	# model sees 300 (nested) before the outer 200 reaches it.
	var once := [true]
	economy.stock_capacity_changed.connect(func(s: int, capacity: int) -> void:
		if once[0] and capacity == 200:
			once[0] = false
			economy.set_stock_capacity(s, 300))
	# Disconnect and reconnect the model so it is delivered after the nesting listener.
	model.release()
	assert_bool(model.bind(_context(), PackedStringArray(["gold", "wood"]))).is_true()
	economy.set_stock_capacity(stock, 200)
	assert_int(economy.stock_capacity(stock)).is_equal(300)
	assert_int(model.get_capacity()).is_equal(300)


func test_population_changed_follows_the_local_team_only() -> void:
	var model := _model()
	var updates := [0]
	model.population_updated.connect(func() -> void: updates[0] += 1)
	population.add(EntityId.pack(50, 1), TEAM + 1, 8, 0)
	assert_int(updates[0]).is_equal(0)
	assert_str(model.get_population_text()).is_equal("0 / 0")
	population.add(EntityId.pack(51, 1), TEAM, 8, 0)
	population.add(EntityId.pack(52, 1), TEAM, 0, 2)
	assert_int(updates[0]).is_equal(2)
	assert_int(model.get_population_used()).is_equal(2)
	assert_int(model.get_population_capacity()).is_equal(8)


func test_production_blocked_highlights_until_the_head_item_starts_or_is_cancelled() -> void:
	var model := _model()
	var updates := [0]
	model.population_updated.connect(func() -> void: updates[0] += 1)
	_producer_event(GameEvents.PRODUCTION_BLOCKED)
	assert_bool(model.is_population_blocked()).is_true()
	assert_int(updates[0]).is_equal(1)
	# Progress and queueing say nothing about the hold; cancelling an item behind the head keeps it.
	_producer_event(GameEvents.PRODUCTION_QUEUED, PRODUCER, {"index": 1})
	_producer_event(GameEvents.PRODUCTION_CANCELLED, PRODUCER, {"index": 1})
	assert_bool(model.is_population_blocked()).is_true()
	assert_int(updates[0]).is_equal(1)
	# Another producer of another entity starting does not release this one.
	_producer_event(GameEvents.PRODUCTION_STARTED, EntityId.pack(8, 1))
	assert_bool(model.is_population_blocked()).is_true()
	_producer_event(GameEvents.PRODUCTION_STARTED)
	assert_bool(model.is_population_blocked()).is_false()
	_producer_event(GameEvents.PRODUCTION_BLOCKED)
	_producer_event(GameEvents.PRODUCTION_CANCELLED, PRODUCER, {"index": 0})
	assert_bool(model.is_population_blocked()).is_false()
	assert_int(updates[0]).is_equal(4)


func test_team_of_keeps_only_the_local_teams_producers() -> void:
	var hud := _context()
	var enemy := EntityId.pack(9, 1)
	hud.bind({"team_of": func(id: int) -> int: return TEAM + 1 if id == enemy else TEAM})
	var model := ResourceBarModel.new()
	model.bind(hud, PackedStringArray(["gold"]))
	_producer_event(GameEvents.PRODUCTION_BLOCKED, enemy)
	assert_bool(model.is_population_blocked()).is_false()
	_producer_event(GameEvents.PRODUCTION_BLOCKED)
	assert_bool(model.is_population_blocked()).is_true()


## The real path: a ProductionComponent on the context's channel holds for population, the bar highlights;
## cancelling the held unit (PRODUCTION_CANCELLED, #412) clears it.
func test_a_real_producer_blocks_and_its_cancel_clears_the_highlight() -> void:
	var model := _model()
	var host: Host = auto_free(Host.new())
	var production := ProductionComponent.new()
	production.channel = channel
	host.add_child(production)
	production.owner = host
	add_child(host)
	production.set_physics_process(false)
	production.use_population(population, TEAM)
	assert_bool(production.request(PackedScene.new(), 1.0, 0, 2)).is_true()
	assert_bool(production.is_population_blocked()).is_true()
	assert_bool(model.is_population_blocked()).is_true()
	assert_int(production.cancel(0)).is_equal(0)
	assert_bool(model.is_population_blocked()).is_false()
	# Blocked again, then a provider is built: the start releases it.
	production.request(PackedScene.new(), 1.0, 0, 2)
	assert_bool(model.is_population_blocked()).is_true()
	population.add(EntityId.pack(40, 1), TEAM, 5, 0)
	production.advance(0.1)
	assert_bool(production.is_producing()).is_true()
	assert_bool(model.is_population_blocked()).is_false()
	assert_str(model.get_population_text()).is_equal("2 / 5")


func _held_producer(id: int) -> Host:
	var host: Host = Host.new()
	host.entity_id = id
	var production := ProductionComponent.new()
	production.channel = channel
	host.add_child(production)
	production.owner = host
	add_child(host)
	production.set_physics_process(false)
	production.use_population(population, TEAM)
	production.request(PackedScene.new(), 1.0, 0, 2)
	assert_bool(production.is_population_blocked()).is_true()
	return host


## Review of #491: two held producers are destroyed (one freed now, one queued for deletion); each sends
## PRODUCTION_CANCELLED for its held head item, so the highlight goes.
func test_destroying_every_held_producer_clears_the_highlight() -> void:
	var model := _model()
	var first := _held_producer(EntityId.pack(20, 1))
	var second := _held_producer(EntityId.pack(21, 1))
	assert_bool(model.is_population_blocked()).is_true()
	first.free()
	assert_bool(model.is_population_blocked()).override_failure_message("the second producer is still held").is_true()
	second.queue_free()
	await get_tree().process_frame
	assert_bool(is_instance_valid(second)).is_false()
	assert_bool(model.is_population_blocked()).is_false()


## Two units in training reserve their population: the bar shows everything taken, and the tooltip the split.
func test_population_counts_units_in_training_and_the_tooltip_splits_them() -> void:
	population.add(EntityId.pack(40, 1), TEAM, 10, 0)
	population.add(EntityId.pack(41, 1), TEAM, 0, 6)
	var model := _model()
	for i in 2:
		var host: Host = auto_free(Host.new())
		host.entity_id = EntityId.pack(30 + i, 1)
		var production := ProductionComponent.new()
		production.channel = channel
		host.add_child(production)
		production.owner = host
		add_child(host)
		production.set_physics_process(false)
		production.use_population(population, TEAM)
		production.request(PackedScene.new(), 5.0, 0, 1)
		assert_bool(production.is_producing()).is_true()
	assert_str(model.get_population_text()).is_equal("8 / 10")
	assert_int(model.get_population_reserved()).is_equal(2)
	assert_str(model.get_population_tooltip()).is_equal("6 in use, 2 in training")
	_producer_event(GameEvents.PRODUCTION_BLOCKED)
	assert_str(model.get_population_tooltip()).is_equal("6 in use, 2 in training; production waits for population")


func test_release_and_rebind_stop_the_old_sources() -> void:
	var model := _model()
	var hud := model.context
	model.release()
	economy.deposit(stock, "gold", 10)
	assert_int(model.get_amount(0)).is_equal(50)
	assert_int(channel.subscriber_count()).is_equal(0)
	model.bind(hud, PackedStringArray(["gold"]))
	model.bind(hud, PackedStringArray(["gold"]))
	assert_int(channel.subscriber_count()).is_equal(1)
	assert_int(model.get_amount(0)).is_equal(60)


## A context without the modules: the bar warns once per module and shows what it can.
func test_a_context_without_modules_warns_and_does_not_fail() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	var model := ResourceBarModel.new()
	assert_bool(model.bind(hud, PackedStringArray(["gold"]))).is_false()
	assert_int(hud.warnings.size()).is_equal(2)
	assert_str(hud.warnings[0]).contains("ResourceBar").contains("economy")
	assert_str(hud.warnings[1]).contains("ResourceBar").contains("population")
	assert_int(model.get_amount(0)).is_equal(0)
	assert_bool(model.has_population()).is_false()
	# Without population shown, only the economy is required.
	var quiet: HudContext = auto_free(HudContext.new())
	quiet.bind({"economy": economy, "local_team": TEAM})
	assert_bool(ResourceBarModel.new().bind(quiet, PackedStringArray(["gold"]), false)).is_true()
	assert_array(Array(quiet.warnings)).is_empty()


func _bar(hud: HudContext, types := PackedStringArray(["gold"])) -> ResourceBar:
	var bar: ResourceBar = (load(BAR_SCENE) as PackedScene).instantiate()
	bar.resource_types = types
	hud.add_child(bar)
	if not hud.is_inside_tree():
		add_child(hud)
	return bar


func _amount_label(item: Control) -> Label:
	return item.get_node(^"Amount") as Label


func test_the_bar_draws_the_model_and_highlights_population_blocked() -> void:
	population.add(EntityId.pack(40, 1), TEAM, 4, 0)
	var bar := _bar(_context())
	assert_int(bar.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	assert_str(_amount_label(bar.get_item("gold")).text).is_equal("gold 50")
	assert_str(_amount_label(bar.get_population_item()).text).is_equal("pop 0 / 4")
	economy.deposit(stock, "gold", 25)
	assert_str(_amount_label(bar.get_item("gold")).text).is_equal("gold 75")
	var icon := PlaceholderTexture2D.new()
	bar.icons = {"gold": icon}
	bar.rebind()
	assert_str(_amount_label(bar.get_item("gold")).text).is_equal("75")
	assert_object((bar.get_item("gold").get_node(^"Icon") as TextureRect).texture).is_same(icon)
	var pop_label := _amount_label(bar.get_population_item())
	assert_str(String(pop_label.theme_type_variation)).is_empty()
	_producer_event(GameEvents.PRODUCTION_BLOCKED)
	assert_str(String(pop_label.theme_type_variation)).is_equal(String(ResourceBar.WARNING_VARIATION))
	_producer_event(GameEvents.PRODUCTION_STARTED)
	assert_str(String(pop_label.theme_type_variation)).is_empty()


## A game binds in its own _ready, after the bar's: no warning when bind() comes in the same frame.
func test_a_bind_later_in_the_frame_gives_no_warning() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	var bar := _bar(hud)
	hud.bind({"economy": economy, "population": population, "local_team": TEAM})
	await get_tree().process_frame
	assert_array(Array(hud.warnings)).is_empty()
	assert_str(_amount_label(bar.get_item("gold")).text).is_equal("gold 50")


func test_the_bar_rebinds_when_the_context_binds_again() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	var bar := _bar(hud)
	# Nothing bound yet: the bar waits for the end of the frame, then warns and shows an empty stock.
	assert_array(Array(hud.warnings)).is_empty()
	assert_bool(bar.get_population_item().visible).is_false()
	await get_tree().process_frame
	assert_int(hud.warnings.size()).is_equal(2)
	assert_str(_amount_label(bar.get_item("gold")).text).is_equal("gold 0")
	hud.bind({"economy": economy, "population": population, "local_team": TEAM})
	assert_str(_amount_label(bar.get_item("gold")).text).is_equal("gold 50")
	assert_bool(bar.get_population_item().visible).is_true()


## Moved under another context, the bar leaves the old one and reads the new one.
func test_a_moved_bar_follows_its_new_context() -> void:
	var first := _context()
	var bar := _bar(first)
	var second: HudContext = auto_free(HudContext.new())
	var economy_b := EconomyModule.new()
	economy_b.deposit(economy_b.create_team_stock(TEAM, -1), "gold", 7)
	second.bind({"economy": economy_b, "population": population, "local_team": TEAM})
	add_child(second)
	bar.reparent(second)
	assert_object(bar.context).is_same(second)
	assert_str(_amount_label(bar.get_item("gold")).text).is_equal("gold 7")
	economy.deposit(stock, "gold", 5)
	assert_str(_amount_label(bar.get_item("gold")).text).is_equal("gold 7")
	first.bind({})
	assert_object(bar.context).is_same(second)


## A theme swap changes the look and nothing else: the same items, texts and highlight.
func test_a_theme_swap_keeps_the_state() -> void:
	var hud := _context()
	var bar := _bar(hud, PackedStringArray(["gold", "wood"]))
	_producer_event(GameEvents.PRODUCTION_BLOCKED)
	var before := [_amount_label(bar.get_item("gold")).text, _amount_label(bar.get_item("wood")).text,
		_amount_label(bar.get_population_item()).text, _amount_label(bar.get_population_item()).theme_type_variation]
	var other := Theme.new()
	other.set_color(&"font_color", &"Label", Color.RED)
	hud.theme = other
	await get_tree().process_frame
	var after := [_amount_label(bar.get_item("gold")).text, _amount_label(bar.get_item("wood")).text,
		_amount_label(bar.get_population_item()).text, _amount_label(bar.get_population_item()).theme_type_variation]
	assert_array(after).is_equal(before)
	assert_that(_amount_label(bar.get_item("gold")).get_theme_color(&"font_color")).is_equal(Color.RED)


## The bar does no work per frame and allocates no objects to show a change of a type it already lists.
func test_no_per_frame_work_or_allocation() -> void:
	var bar := _bar(_context())
	await get_tree().process_frame
	assert_bool(bar.is_processing()).is_false()
	assert_bool(bar.is_physics_processing()).is_false()
	economy.deposit(stock, "gold", 1)
	population.add(EntityId.pack(40, 1), TEAM, 4, 0)
	_producer_event(GameEvents.PRODUCTION_BLOCKED)
	_producer_event(GameEvents.PRODUCTION_STARTED)
	var event_blocked := GameEvent.create(GameEvents.PRODUCTION_BLOCKED, PRODUCER, EntityId.INVALID, null, {"kind": "unit"})
	var event_started := GameEvent.create(GameEvents.PRODUCTION_STARTED, PRODUCER, EntityId.INVALID, null, {"kind": "unit"})
	for i in 60:
		await get_tree().process_frame
	# 200 rounds of a listed type's change and the blocked highlight: the same items are redrawn. One object
	# per round would add hundreds; the counts may only fall (the C# GC finalizes earlier suites' modules).
	var objects := Performance.get_monitor(Performance.OBJECT_COUNT)
	var nodes := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var resources := Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	for i in 200:
		economy.deposit(stock, "gold", 1)
		channel.emit(event_blocked)
		channel.emit(event_started)
	assert_float(Performance.get_monitor(Performance.OBJECT_COUNT)).is_less_equal(objects)
	assert_float(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)).is_equal(nodes)
	assert_float(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)).is_less_equal(resources)
	assert_str(_amount_label(bar.get_item("gold")).text).is_equal("gold 251")
