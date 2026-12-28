extends GdUnitTestSuite
## #414: the HUD production queue. ProductionQueueModel follows the selected producer through the selection
## and the ProductionComponent's own signals, without rendering: queue, progress, cancel (with the refund
## the component reports), population blocked, completed, the rally, and a producer destroyed while shown;
## ProductionQueue draws it, cancels on click, stops the mouse, does nothing per frame and keeps its state
## through a theme swap.

const QUEUE_SCENE := "res://addons/cohors/ui/production_queue/production_queue.tscn"
const TEAM := 0

var viewport: SubViewport
var registry: EntityRegistry
var manager: SelectionManager
var selection_channel: EventChannel
var combat_channel: EventChannel
var economy: EconomyModule
var population: PopulationModule
var stock := -1
var footman: CatalogEntry
var catalog: Catalog


func before_test() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(800, 600)
	viewport.own_world_3d = true
	add_child(viewport)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.look_at_from_position(Vector3(0.0, 20.0, 20.0), Vector3.ZERO)
	registry = EntityRegistry.new()
	viewport.add_child(registry)
	selection_channel = EventChannel.new()
	selection_channel.warn_without_listeners = false
	combat_channel = EventChannel.new()
	combat_channel.warn_without_listeners = false
	manager = SelectionManager.new()
	manager.set_process(false)
	manager.selection_events = selection_channel
	viewport.add_child(manager)
	economy = EconomyModule.new()
	stock = economy.create_team_stock(TEAM, -1)
	economy.deposit(stock, "gold", 200)
	population = PopulationModule.new()
	footman = CatalogEntry.new()
	footman.id = &"footman"
	footman.display_name = "Footman"
	footman.icon = PlaceholderTexture2D.new()
	footman.scene = PackedScene.new()
	footman.cost = {"gold": 40}
	footman.time = 2.0
	footman.population = 1
	catalog = Catalog.new()
	catalog.entries = [footman]


func after_test() -> void:
	if viewport != null:
		remove_child(viewport)
		viewport.free()


func _entity(with_production: bool, refund_fraction := 0.0, health := 0) -> BaseEntity:
	var body := StaticBody3D.new()
	body.set_script(BaseEntity)
	var entity := body as Node as BaseEntity
	var components := Node.new()
	components.name = "Components"
	body.add_child(components)
	var selectable := SelectableComponent.new()
	selectable.root_entity = entity
	components.add_child(selectable)
	if with_production:
		var production := ProductionComponent.new()
		production.auto_step = false
		production.max_queue_size = 4
		production.cancel_refund_fraction = refund_fraction
		components.add_child(production)
		production.owner = body
	if health > 0:
		var damageable := DamageableComponent.new()
		damageable.max_health = health
		components.add_child(damageable)
		damageable.owner = body
	viewport.add_child(body)
	return entity


func _production(entity: BaseEntity) -> ProductionComponent:
	return entity.get_component(ProductionComponent) as ProductionComponent


## As a game's spawner does: each produced unit takes the population its production reserved.
func _spawn_into_population(production: ProductionComponent) -> void:
	var spawned := [100]
	production.production_completed.connect(func(_scene: PackedScene, _exit: Vector2, _rally: Dictionary) -> void:
		spawned[0] += 1
		population.add(EntityId.pack(spawned[0], 1), TEAM, 0, 1))


func _context() -> HudContext:
	var hud: HudContext = auto_free(HudContext.new())
	hud.bind({"selection": manager, "catalog": catalog, "combat_channel": combat_channel})
	return hud


func _model(hud: HudContext = null) -> ProductionQueueModel:
	var model := ProductionQueueModel.new()
	assert_bool(model.bind(hud if hud != null else _context())).is_true()
	return model


## The producer is the selection's first entity with a ProductionComponent; none shows nothing.
func test_the_selection_picks_the_producer() -> void:
	var model := _model()
	var changes := [0]
	model.producer_changed.connect(func() -> void: changes[0] += 1)
	assert_bool(model.has_producer()).is_false()
	var unit := _entity(false)
	var barracks := _entity(true)
	manager.select_ids([unit.entity_id] as Array[int])
	assert_bool(model.has_producer()).is_false()
	assert_int(changes[0]).is_equal(0)
	manager.select_ids([unit.entity_id, barracks.entity_id] as Array[int])
	assert_object(model.producer).is_same(_production(barracks))
	assert_int(model.producer_id).is_equal(barracks.entity_id)
	assert_int(changes[0]).is_equal(1)
	manager.clear_selection()
	assert_bool(model.has_producer()).is_false()
	assert_int(changes[0]).is_equal(2)
	# Bound while a producer is selected: shown at once.
	manager.select_ids([barracks.entity_id] as Array[int])
	assert_bool(_model().has_producer()).is_true()


## Queue and progress: items with their entry's name and icon; the head's progress from production_progress.
func test_queue_and_progress_follow_the_producer() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	manager.select_ids([barracks.entity_id] as Array[int])
	var model := _model()
	var queued := [0]
	var progressed := [0]
	model.queue_changed.connect(func() -> void: queued[0] += 1)
	model.progress_changed.connect(func() -> void: progressed[0] += 1)
	assert_bool(production.request_entry(footman)).is_true()
	assert_bool(production.request_item(&"plate_armor", 1.0)).is_true()
	assert_bool(production.request(PackedScene.new(), 1.0)).is_true()
	assert_int(model.get_item_count()).is_equal(3)
	assert_str(String(model.get_item_kind(0))).is_equal("footman")
	assert_str(model.get_item_name(0)).is_equal("Footman")
	assert_object(model.get_item_icon(0)).is_same(footman.icon)
	assert_str(String(model.get_item_kind(1))).is_equal("plate_armor")
	assert_str(model.get_item_name(1)).is_equal("Plate Armor")
	assert_object(model.get_item_icon(1)).is_null()
	assert_str(String(model.get_item_kind(2))).is_equal(String(ProductionQueueModel.DEFAULT_KIND))
	assert_int(queued[0]).is_greater_equal(3)
	assert_float(model.get_progress()).is_equal(0.0)
	production.advance(0.5)
	assert_float(model.get_progress()).is_equal_approx(0.25, 0.0001)
	assert_int(progressed[0]).is_equal(1)
	assert_str(model.get_item_tooltip(0)).is_equal("Footman (in progress). Click to cancel.")


## Cancel: the component's cancel, its reported refund returned; a charged entry refunds the stock itself.
func test_cancel_returns_what_the_component_reports() -> void:
	var barracks := _entity(true, 0.5)
	var production := _production(barracks)
	production.use_economy(economy, stock)
	manager.select_ids([barracks.entity_id] as Array[int])
	var model := _model()
	production.request_entry(footman)
	production.request_entry(footman)
	production.request(PackedScene.new(), 1.0, 30)
	assert_int(economy.stock_amount(stock, "gold")).is_equal(120)
	assert_dict(model.get_refund(1)).is_equal({"gold": 20})
	assert_str(model.get_item_tooltip(1)).is_equal("Footman. Click to cancel: refunds 20 gold.")
	# A charged entry: refunded into the stock by the component, which reports 0.
	assert_int(model.cancel(1)).is_equal(0)
	assert_int(economy.stock_amount(stock, "gold")).is_equal(140)
	assert_int(model.get_item_count()).is_equal(2)
	# An uncharged request() item: the component reports floor(cost * fraction) for the game to pay.
	assert_int(model.cancel(1)).is_equal(15)
	assert_int(model.get_item_count()).is_equal(1)
	assert_int(model.cancel(5)).is_equal(-1)
	# Cancelling the head clears its progress.
	production.advance(0.5)
	model.cancel(0)
	assert_int(model.get_item_count()).is_equal(0)
	assert_float(model.get_progress()).is_equal(0.0)


## The refund preview reads what the queue charged: a request_item() charge too, not only a catalog cost.
func test_the_refund_preview_reads_what_the_queue_charged() -> void:
	var barracks := _entity(true, 0.5)
	var production := _production(barracks)
	production.use_economy(economy, stock)
	manager.select_ids([barracks.entity_id] as Array[int])
	var model := _model()
	assert_bool(production.request_item(&"footman", 1.0, 0, 0, {"gold": 60})).is_true()
	assert_bool(production.request(PackedScene.new(), 1.0, 30)).is_true()
	assert_dict(production.get_charge(0)).is_equal({"gold": 60})
	assert_dict(production.get_charge(1)).is_empty()
	assert_dict(production.get_charge(7)).is_empty()
	assert_dict(model.get_refund(0)).is_equal({"gold": 30})
	assert_dict(model.get_refund(1)).is_empty()
	assert_int(model.cancel(0)).is_equal(0)
	assert_int(economy.stock_amount(stock, "gold")).is_equal(170)


## Blocked (#343): the head waits for population; a provider lets it start; cancelling a held head clears it.
func test_population_blocked_until_it_fits() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	production.use_population(population, TEAM)
	_spawn_into_population(production)
	manager.select_ids([barracks.entity_id] as Array[int])
	var model := _model()
	production.request_entry(footman)
	assert_bool(model.is_blocked()).is_true()
	assert_str(model.get_item_tooltip(0)).starts_with("Footman (waits for population).")
	population.add(EntityId.pack(40, 1), TEAM, 1, 0)
	production.advance(0.1)
	assert_bool(model.is_blocked()).is_false()
	assert_float(model.get_progress()).is_greater(0.0)
	# The next one is held behind it; cancelling the held head (after the first completes) clears the state.
	production.request_entry(footman)
	production.advance(2.0)
	assert_int(model.get_item_count()).is_equal(1)
	assert_bool(model.is_blocked()).is_true()
	model.cancel(0)
	assert_bool(model.is_blocked()).is_false()
	assert_int(model.get_item_count()).is_equal(0)


## Completed: the finished item leaves the queue and the next one starts from zero.
func test_a_completed_item_leaves_the_queue() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	manager.select_ids([barracks.entity_id] as Array[int])
	var model := _model()
	production.request_entry(footman)
	production.request_item(&"plate_armor", 1.0)
	production.advance(2.0)
	assert_int(model.get_item_count()).is_equal(1)
	assert_str(String(model.get_item_kind(0))).is_equal("plate_armor")
	assert_float(model.get_progress()).is_equal(0.0)
	production.advance(1.0)
	assert_int(model.get_item_count()).is_equal(0)


## Rally (#344): rally_changed updates the text; the button starts CommandManager targeting for a MOVE.
func test_the_rally_and_its_button() -> void:
	var barracks := _entity(true)
	var mine := _entity(false)
	var production := _production(barracks)
	manager.select_ids([barracks.entity_id] as Array[int])
	var hud := _context()
	hud.kind_of = func(id: int) -> StringName: return &"gold_mine" if id == mine.entity_id else &""
	var model := _model(hud)
	var rallies := [0]
	model.rally_changed.connect(func() -> void: rallies[0] += 1)
	assert_str(model.get_rally_text()).is_equal("No rally")
	production.set_rally_point(Vector2(3, 4))
	assert_int(rallies[0]).is_equal(1)
	assert_str(model.get_rally_text()).is_equal("Rally: ground")
	assert_vector(model.get_rally()["position"]).is_equal(Vector2(3, 4))
	production.set_rally_target(mine.entity_id, Vector2(5, 0))
	assert_str(model.get_rally_text()).is_equal("Rally: Gold Mine")
	# No CommandManager: the button cannot start, and says so once.
	assert_bool(model.can_set_rally()).is_false()
	assert_bool(model.begin_rally()).is_false()
	assert_bool(model.begin_rally()).is_false()
	assert_int(hud.warnings.size()).is_equal(1)
	assert_str(hud.warnings[0]).contains("ProductionQueue").contains("commands")
	var commands := CommandManager.new()
	commands.selection_events = selection_channel
	commands.set_process(false)
	viewport.add_child(commands)
	manager.clear_selection()
	manager.select_ids([barracks.entity_id] as Array[int])
	hud.bind({"commands": commands})
	model = _model(hud)
	assert_bool(model.can_set_rally()).is_true()
	assert_bool(model.begin_rally()).is_true()
	assert_bool(commands.is_targeting()).is_true()
	assert_str(String(commands.get_targeting_type())).is_equal(String(Command.MOVE))
	commands.cancel_targeting()


func _connections_of(production: ProductionComponent) -> int:
	var count := 0
	for signal_name in [&"production_queued", &"production_started", &"production_progress", &"production_completed",
			&"production_cancelled", &"production_blocked", &"rally_changed", &"item_completed", &"item_cancelled", &"tree_exiting"]:
		count += production.get_signal_connection_list(signal_name).size()
	return count


## Review of #491: the producer destroyed while the queue shows it. Freed: the model lets go at once.
func test_a_producer_freed_while_shown_is_released() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	production.use_population(population, TEAM)
	manager.select_ids([barracks.entity_id] as Array[int])
	var model := _model()
	production.request_entry(footman)
	assert_bool(model.is_blocked()).is_true()
	barracks.queue_free()
	await get_tree().process_frame
	assert_bool(model.has_producer()).is_false()
	assert_object(model.producer).is_null()
	assert_int(model.get_item_count()).is_equal(0)
	assert_bool(model.is_blocked()).is_false()
	assert_str(model.get_rally_text()).is_empty()


## ENTITY_DESTROYED of the producer (it stays in the tree while it dies): every connection to it goes.
func test_a_destroyed_producer_is_released_before_it_leaves_the_tree() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	var start := _connections_of(production)
	manager.select_ids([barracks.entity_id] as Array[int])
	var model := _model()
	production.request_entry(footman)
	assert_int(_connections_of(production)).is_greater(start)
	combat_channel.emit(GameEvent.create(GameEvents.ENTITY_DESTROYED, barracks.entity_id))
	assert_bool(model.has_producer()).is_false()
	assert_int(_connections_of(production)).is_equal(start)
	# Its signals no longer reach the model.
	production.request_entry(footman)
	assert_int(model.get_item_count()).is_equal(0)


## A destroyed producer that stays in the tree is skipped when the queue looks for one, at bind() too.
func test_a_destroyed_producer_is_skipped_on_discovery() -> void:
	var a := _entity(true, 0.0, 10)
	var b := _entity(true)
	var damageable := a.get_component(DamageableComponent) as DamageableComponent
	damageable.apply_damage(50)
	assert_bool(damageable.is_alive()).is_false()
	manager.select_ids([a.entity_id, b.entity_id] as Array[int])
	var model := _model()
	assert_object(model.producer).is_same(_production(b))
	manager.select_ids([a.entity_id] as Array[int])
	assert_bool(model.has_producer()).is_false()
	manager.select_ids([a.entity_id, b.entity_id] as Array[int])
	assert_int(model.producer_id).is_equal(b.entity_id)


## With [A, B] selected, A destroyed while it stays in the tree: B is shown at once, without a selection change.
func test_the_next_producer_shows_when_the_shown_one_is_destroyed() -> void:
	var a := _entity(true, 0.0, 10)
	var b := _entity(true)
	manager.select_ids([a.entity_id, b.entity_id] as Array[int])
	var model := _model()
	assert_int(model.producer_id).is_equal(a.entity_id)
	(a.get_component(DamageableComponent) as DamageableComponent).apply_damage(50)
	combat_channel.emit(GameEvent.create(GameEvents.ENTITY_DESTROYED, a.entity_id))
	assert_int(model.producer_id).is_equal(b.entity_id)
	assert_object(model.producer).is_same(_production(b))


## A queue dropped without a per-item signal (use_population) empties the shown queue: queue_reset.
func test_a_queue_reset_empties_the_shown_queue() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	manager.select_ids([barracks.entity_id] as Array[int])
	var model := _model()
	production.request_entry(footman)
	production.request_entry(footman)
	production.advance(0.5)
	assert_int(model.get_item_count()).is_equal(2)
	var changes := [0]
	model.queue_changed.connect(func() -> void: changes[0] += 1)
	production.use_population(population, TEAM)
	assert_int(production.get_count()).is_equal(0)
	assert_int(model.get_item_count()).is_equal(0)
	assert_float(model.get_progress()).is_equal(0.0)
	assert_int(changes[0]).is_equal(1)


## A request() scene with no resource path (built in memory) is still its catalog entry: kind, name and icon.
func test_an_in_memory_scene_is_its_catalog_entry() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	manager.select_ids([barracks.entity_id] as Array[int])
	var model := _model()
	assert_str(footman.scene.resource_path).is_empty()
	assert_bool(production.request(footman.scene, 1.0, 0)).is_true()
	assert_bool(production.request(PackedScene.new(), 1.0, 0)).is_true()
	assert_str(String(model.get_item_kind(0))).is_equal("footman")
	assert_str(model.get_item_name(0)).is_equal("Footman")
	assert_object(model.get_item_icon(0)).is_same(footman.icon)
	assert_str(String(model.get_item_kind(1))).is_equal(String(ProductionQueueModel.DEFAULT_KIND))


func test_a_context_without_a_selection_warns_and_does_not_fail() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	var model := ProductionQueueModel.new()
	assert_bool(model.bind(hud)).is_false()
	assert_int(hud.warnings.size()).is_equal(1)
	assert_str(hud.warnings[0]).contains("ProductionQueue").contains("selection")
	assert_bool(model.has_producer()).is_false()
	assert_int(model.cancel(0)).is_equal(-1)
	assert_bool(model.begin_rally()).is_false()


func test_release_stops_every_source() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	var start := _connections_of(production)
	manager.select_ids([barracks.entity_id] as Array[int])
	var model := _model()
	model.release()
	assert_int(_connections_of(production)).is_equal(start)
	assert_bool(manager.selection_changed.is_connected(model._on_selection_changed)).is_false()
	manager.clear_selection()
	manager.select_ids([barracks.entity_id] as Array[int])
	assert_bool(model.has_producer()).is_false()


func _queue(hud: HudContext) -> ProductionQueue:
	var queue: ProductionQueue = (load(QUEUE_SCENE) as PackedScene).instantiate()
	hud.add_child(queue)
	if not hud.is_inside_tree():
		add_child(hud)
	return queue


func test_the_queue_draws_the_model_and_cancels_on_click() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	production.use_population(population, TEAM)
	_spawn_into_population(production)
	population.add(EntityId.pack(40, 1), TEAM, 1, 0)
	var queue := _queue(_context())
	assert_int(queue.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	assert_bool(queue.visible).is_false()
	manager.select_ids([barracks.entity_id] as Array[int])
	assert_bool(queue.visible).is_true()
	production.request_entry(footman)
	production.request_entry(footman)
	production.request_item(&"plate_armor", 1.0)
	assert_int(queue.get_item_count()).is_equal(3)
	var head := queue.get_item(0)
	assert_object((head.get_node(^"Icon") as TextureRect).texture).is_same(footman.icon)
	assert_bool((head.get_node(^"Name") as Label).visible).is_false()
	var research := queue.get_item(2)
	assert_str((research.get_node(^"Name") as Label).text).is_equal("Plate Armor")
	assert_bool((research.get_node(^"Name") as Label).visible).is_true()
	assert_int((head as Control).mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	production.advance(1.0)
	var bar := queue.get_node(^"Column/Progress") as ProgressBar
	assert_float(bar.value).is_equal_approx(0.5, 0.0001)
	# The first completes; the second waits for population.
	production.advance(1.0)
	var blocked := queue.get_node(^"Column/Status/Blocked") as Label
	assert_bool(blocked.visible).is_true()
	assert_str(String(blocked.theme_type_variation)).is_equal("HudWarningLabel")
	assert_int(queue.get_item_count()).is_equal(2)
	assert_object(queue.get_item(2)).is_null()
	# Clicking the held head cancels it.
	(queue.get_item(0) as BaseButton).pressed.emit()
	assert_int(queue.get_item_count()).is_equal(1)
	assert_bool(blocked.visible).is_false()
	assert_str(String(production.get_item(0))).is_equal("plate_armor")
	# The rally text, and its button disabled without a CommandManager.
	production.set_rally_point(Vector2(1, 1))
	assert_str((queue.get_node(^"Column/Status/Rally") as Label).text).is_equal("Rally: ground")
	assert_bool((queue.get_node(^"Column/Status/SetRally") as Button).disabled).is_true()
	# The producer is destroyed while shown: the panel hides.
	barracks.free()
	assert_bool(queue.visible).is_false()
	assert_int(queue.get_item_count()).is_equal(0)


## A theme swap changes the look and nothing else.
func test_a_theme_swap_keeps_the_state() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	var hud := _context()
	var queue := _queue(hud)
	manager.select_ids([barracks.entity_id] as Array[int])
	production.request_item(&"plate_armor", 1.0)
	production.advance(0.25)
	var snapshot := func() -> Array:
		return [queue.visible, queue.get_item_count(), (queue.get_item(0).get_node(^"Name") as Label).text,
			(queue.get_node(^"Column/Progress") as ProgressBar).value, (queue.get_node(^"Column/Status/Rally") as Label).text]
	var start: Array = snapshot.call()
	var other := Theme.new()
	other.set_color(&"font_color", &"Label", Color.RED)
	hud.theme = other
	await get_tree().process_frame
	assert_array(snapshot.call()).is_equal(start)
	assert_that((queue.get_node(^"Column/Status/Rally") as Label).get_theme_color(&"font_color")).is_equal(Color.RED)


## The queue does no work per frame, and a progress step or a queue that shrinks and grows again allocates
## no objects.
func test_no_per_frame_work_or_allocation() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	var queue := _queue(_context())
	manager.select_ids([barracks.entity_id] as Array[int])
	production.request_item(&"long", 1000.0)
	production.request_item(&"plate_armor", 1.0)
	await get_tree().process_frame
	assert_bool(queue.is_processing()).is_false()
	assert_bool(queue.is_physics_processing()).is_false()
	# One round first: what the first change creates once (lazily) is not per change.
	production.advance(0.1)
	production.cancel(1)
	production.request_item(&"plate_armor", 1.0)
	for i in 30:
		await get_tree().process_frame
	var nodes := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var resources := Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	var objects := Performance.get_monitor(Performance.OBJECT_COUNT)
	for i in 200:
		production.advance(0.1)
		production.cancel(1)
		production.request_item(&"plate_armor", 1.0)
	# Read every count before the first assert: an assert creates objects of its own.
	var nodes_after := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var resources_after := Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	var objects_after := Performance.get_monitor(Performance.OBJECT_COUNT)
	assert_float(nodes_after).is_equal(nodes)
	assert_float(resources_after).is_less_equal(resources)
	assert_float(objects_after).is_less_equal(objects)
	assert_float((queue.get_node(^"Column/Progress") as ProgressBar).value).is_equal_approx(0.0201, 0.00001)


## Why `label` does not draw its text inside `box` (review of #541), or "" when it does: its rect is inside the
## box, and the text needs no more room than the label has. One line must be no wider than the label; wrapped
## text must show every line with every word no wider than the label. A label that trims with an ellipsis
## fits by construction; clip_text cuts letters off, so it does not count.
func _overflow(label: Label, box: Control) -> String:
	if not box.get_global_rect().grow(0.5).encloses(label.get_global_rect()):
		return "%s %s is not inside %s" % [label.name, label.get_global_rect(), box.get_global_rect()]
	var font := label.get_theme_font(&"font")
	var font_size := label.get_theme_font_size(&"font_size")
	var trims := label.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING
	var width := func(text: String) -> float:
		return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if label.autowrap_mode == TextServer.AUTOWRAP_OFF:
		if trims or width.call(label.text) <= label.size.x:
			return ""
		return "\"%s\" is %.0f px wide in a %.0f px label" % [label.text, width.call(label.text), label.size.x]
	for word in label.text.split(" ", false):
		if width.call(word) > label.size.x and not trims:
			return "\"%s\" is %.0f px wide in a %.0f px label" % [word, width.call(word), label.size.x]
	if label.get_line_count() > label.get_visible_line_count() and not trims:
		return "%d lines, %d visible" % [label.get_line_count(), label.get_visible_line_count()]
	return ""


## Review of #541: an item without an icon draws its name, which was clipped on both sides ("late Armo"). The
## name wraps, and a long one ends in an ellipsis, inside its item.
func test_a_name_without_an_icon_stays_inside_its_item() -> void:
	var barracks := _entity(true)
	var production := _production(barracks)
	var queue := _queue(_context())
	manager.select_ids([barracks.entity_id] as Array[int])
	production.request_item(&"plate_armor", 1.0)
	production.request_item(&"reinforced_plate_armor_of_the_northern_kingdoms", 1.0)
	await get_tree().process_frame
	await get_tree().process_frame
	for index in 2:
		var item := queue.get_item(index)
		var label := item.get_node(^"Name") as Label
		assert_bool(label.visible).is_true()
		assert_str(_overflow(label, item)).override_failure_message("item %d: %s" % [index, _overflow(label, item)]).is_empty()
	assert_str((queue.get_item(0).get_node(^"Name") as Label).text).is_equal("Plate Armor")
