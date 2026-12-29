extends Node
## Base-builder demo (M6-07): place a building, harvest a resource, queue a unit, and produce it.
## One script for 2D and 3D; the scenes differ only in `dimension`.
##
## Rally and exit (#344): the building rallies to the mine by default (an entity rally: produced units
## walk there and harvest); right-click (the `command` action) on the ground sets a point rally, on the
## mine the entity rally again. A produced unit appears on the completion's exit cell (the rocks east of
## the building block the nearest cells, so it steps around them) and walks to the rally. RouteMarkers
## draws the rally with the waypoint marker.
##
## Built from public modules only: the economy (C-17: CollectableComponent + the team's EconomyModule stock, #406),
## the population ledger (#343: PopulationModule), the production queue (C-18: ProductionComponent)
## and the event channels (E-05, E-06). What a unit costs, takes and needs is data: the `footman`
## entry of `catalog` (#405: a Catalog per dimension, base_builder_catalog_2d.tres / _3d.tres, the same
## numbers and a 2D or 3D scene). The building is a `barracks` producer that charges the stock through
## ProductionComponent.request_entry(). The building provides BUILDING_POPULATION and each unit costs
## the entry's population, so the third unit waits (population blocked) until one is removed. The demo
## never reads a framework field that starts with an underscore. Time advances in step(), a fixed
## step, so a run is the same on every machine and tests call it directly.
##
## Developer console (#403): the key left of 1 opens a DevConsoleOverlay whose commands are the framework's
## (DevConsoleCommands) over this demo's modules: `give gold 1000`, `pop 10`, `spawn footman [team]
## [count]` at the cursor, `finish`, `speed 4`, `pause`, `step [n]`, `reveal` / `fog on|off` for the
## VisionManager's fog. The demo is the clock (set_time_scale ... advance_ticks), as it owns the fixed step.
## Every line reaches `debug_channel` as CONSOLE_COMMAND, logged in `log_console`.
##
## Research (#444): the building also researches `plate_armor` in the same queue
## (ProductionComponent.request_item). When the item completes, the UpgradeModule applies it in the same
## step(): it pays RESEARCH_COST gold from the team stock and adds +2 armor (an AttributeBridge attribute) to
## every footman, those alive and those produced later (UpgradeModule.add_entity). The mine holds enough
## for the research and three footmen, so autoplay still reaches the population block.
##
## HUD (#412): a HudContext bound to the economy, population and production channel holds a ResourceBar
## (the team's gold and population used/capacity, highlighted while population blocks the queue). The
## label below it keeps the rest of the demo's state.
##
## Control groups and the production queue (#414): the building, the mine and each footman are entities of
## an EntityRegistry with a SelectableComponent (the mine is not selectable), so a SelectionManager selects
## them (a box drag; the hosts have no colliders to click) and keeps control groups. A ControlGroupBar (bottom
## left) shows the ten groups; a ProductionQueue (bottom right) shows the selected building's queue, its
## progress, the population block and the rally, with a button that starts a CommandManager MOVE targeting:
## the next click reaches the building's `_on_command_issued`, which sets the rally as a right click does.
## Placing the building selects it and saves it as group 1.
## Command card (#415, bottom centre): while the building is selected (SELECTION_CHANGED on
## `selection_channel`), it is described to the HUD as a `barracks` producer (`describe_entity`). The
## CommandCard shows the catalog's footman at its cell with its hotkey (Q): pressing it queues the unit
## through request_entry(); its tooltip gives the cost and time, and the reason while it is disabled (not
## enough gold, no population room, the queue full).

const STEP := 1.0 / 30.0
## Research (30) and three footmen (40 each).
const START_GOLD := 150
const HARVEST_AMOUNT := 10
const HARVEST_EVERY := 0.5
const TEAM := 0
const BUILDING_POPULATION := 2
## The catalog entry the building produces, and the producer kind the building is.
const UNIT_ID := &"footman"
const PRODUCER_KIND := &"barracks"
## World units a produced unit walks per second.
const UNIT_SPEED := 4.0
const BUILDING_GROUND := Vector2(-4, 0)
const MINE_GROUND := Vector2(5, 0)
## The upgrade the building researches: a key of the queue and an UpgradeModule definition.
const RESEARCH_ID := &"plate_armor"
const RESEARCH_TIME := 1.5
const RESEARCH_COST := 30
const ARMOR_BONUS := 2.0
## Ground cells east of the building that the placement world blocks.
const ROCKS := Rect2(-3, -1, 1, 2)
## Right-click this close to the mine (world units) rallies to the mine instead of the ground.
const MINE_PICK_RADIUS := 1.5
## Vision cells of the demo's fog (VisionManager.fog_size).
const FOG_SIZE := Vector2i(16, 8)
const RESOURCE_BAR_SCENE := "res://addons/cohors/ui/resource_bar/resource_bar.tscn"
const CONTROL_GROUP_BAR_SCENE := "res://addons/cohors/ui/control_group_bar/control_group_bar.tscn"
const PRODUCTION_QUEUE_SCENE := "res://addons/cohors/ui/production_queue/production_queue.tscn"
## The control group placing the building saves it in.
const BUILDING_GROUP := 1
## The kinds the HUD names (HudContext.kind_of): the catalog's footman, and these two.
const BUILDING_KIND := &"barracks"
const MINE_KIND := &"gold_mine"
const COMMAND_CARD_SCENE := "res://addons/cohors/ui/command_card/command_card.tscn"

@export_enum("2D:2", "3D:3") var dimension := 2
## Steps itself from _process when true; tests turn it off and call step().
@export var autoplay := true
## What the demo can make: the `footman` entry (scene, cost, time, population).
@export var catalog: Catalog

signal unit_produced(unit: Node)

var economy: EconomyModule
var population: PopulationModule
## Units' armor (an attribute) and the team's researched upgrades.
var attributes: AttributeBridge
var upgrades: UpgradeModule
var building: Node
var production: ProductionComponent
var mine: CollectableComponent
var mine_host: Node
var units: Array[Node] = []
var unit_ids: Array[int] = []
## The placement adapter the production exit search asks (base_builder_world.gd).
var world: RefCounted
## Draws the building's rally point (RouteMarkers2D or RouteMarkers3D).
var rally_markers: Node
var economy_channel := EventChannel.new()
var production_channel := EventChannel.new()
var log_economy: Array[StringName] = []
## Every economy event, for tests that read payloads (STOCK_CHANGED).
var economy_events: Array[GameEvent] = []
var log_production: Array[StringName] = []
## The developer console (#403) and where its lines go (E-12).
var console_overlay: DevConsoleOverlay
var debug_channel := EventChannel.new()
## Every CONSOLE_COMMAND line run, in order.
var log_console: Array[String] = []
## The fog `reveal` and `fog` change (it steps itself; the demo has no viewers).
var vision: VisionManager
## The HUD (#412): its context and the resource bar in it.
var hud: HudContext
var resource_bar: ResourceBar
## #414: the HUD's control group bar and production queue, and the modules they read.
var control_group_bar: ControlGroupBar
var production_queue: ProductionQueue
var registry: EntityRegistry
var selection: SelectionManager
var commands: CommandManager
var selection_channel := EventChannel.new()
## The command card (#415): the building's production buttons.
var command_card: CommandCard
## Fixed steps run so far.
var tick := 0
## The clock the console drives: simulated seconds per real second, and whether _process steps.
var time_scale := 1.0
var paused := false
## Why each refused research was refused (e.g. "unaffordable").
var research_refusals: Array[String] = []

var _acc := 0.0
var _harvest_timer := 0.0
var _worker := EntityId.pack(900, 1)
var _label := Label.new()
var _kinds := {} # entity id -> kind (HudContext.kind_of)
var _unit_targets := {} # unit -> ground position it walks to
var _unit_harvests := {} # unit -> true once it is harvesting at the mine
var _unit_timers := {} # unit -> harvest timer


func _ready() -> void:
	GenreDemoView.camera(dimension, self)
	_make_selection()
	economy = EconomyModule.new()
	economy.create_team_stock(TEAM, -1)
	economy.stock_changed.connect(_on_stock_changed)
	population = PopulationModule.new()
	population.population_changed.connect(_on_population_changed)
	_make_upgrades()
	economy_channel.domain = &"economy"
	production_channel.domain = &"production"
	economy_channel.warn_without_listeners = false
	production_channel.warn_without_listeners = false
	economy_channel.subscribe(func(e: GameEvent) -> void:
		log_economy.append(e.name)
		economy_events.append(e))
	production_channel.subscribe(func(e: GameEvent) -> void: log_production.append(e.name))
	world = load("res://demo/base_builder/base_builder_world.gd").new(dimension)
	world.block(ROCKS)
	_make_mine()
	_make_rally_markers()
	_make_vision()
	var layer := CanvasLayer.new()
	layer.add_child(_label)
	add_child(layer)
	_make_hud()
	_make_console()
	_refresh()


func _process(delta: float) -> void:
	if not autoplay:
		return
	if paused:
		return
	_acc += delta * time_scale
	while _acc >= STEP:
		_acc -= STEP
		step()
	# Scripted scenario: build, then keep one unit queued while there is gold.
	if building == null:
		place_building(BUILDING_GROUND)
	elif production.get_count() == 0:
		# Once the first unit is out, research its armor; otherwise keep producing.
		if not units.is_empty() and not upgrades.is_owned(TEAM, RESEARCH_ID) and gold() >= RESEARCH_COST:
			research()
		else:
			queue_unit()


func _exit_tree() -> void:
	if production != null and production.item_completed.is_connected(_on_item_completed):
		production.item_completed.disconnect(_on_item_completed)
	if upgrades != null:
		if upgrades.upgrade_applied.is_connected(_on_upgrade_applied):
			upgrades.upgrade_applied.disconnect(_on_upgrade_applied)
		if upgrades.upgrade_refused.is_connected(_on_upgrade_refused):
			upgrades.upgrade_refused.disconnect(_on_upgrade_refused)


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_pressed() and event is InputEventKey:
		match (event as InputEventKey).keycode:
			KEY_B:
				place_building(BUILDING_GROUND)
			KEY_K:
				remove_unit()
			KEY_R:
				research()


func _unhandled_input(event: InputEvent) -> void:
	if InputMap.has_action(&"command") and event.is_action_pressed(&"command") and event is InputEventMouse:
		rally_at(GenreDemoView.screen_to_ground(dimension, get_viewport(), (event as InputEventMouse).position))


## The right-click rally: on the mine, an entity rally to it; elsewhere a point rally. False without a
## building or off the ground.
func rally_at(ground: Vector2) -> bool:
	if production == null or not ground.is_finite():
		return false
	if ground.distance_to(MINE_GROUND) <= MINE_PICK_RADIUS:
		production.set_rally_target(mine_host.entity_id, GenreDemoView.from_ground(dimension, MINE_GROUND))
	else:
		production.set_rally_point(GenreDemoView.from_ground(dimension, ground))
	return true


## Puts the building down. False when there already is one.
func place_building(ground: Vector2) -> bool:
	if building != null:
		return false
	var host := _make_host(ground)
	building = host
	GenreDemoView.marker(dimension, host, Color(0.55, 0.4, 0.25), 2.0)
	production = ProductionComponent.new()
	production.max_queue_size = 3
	production.cancel_refund_fraction = 1.0
	production.channel = production_channel
	production.producer_kind = PRODUCER_KIND
	var unit_size := 1.0 if dimension == 3 else GenreDemoView.SCALE_2D
	production.footprint_size = Vector2(2, 2) * unit_size
	production.exit_cell_size = unit_size
	production.placement_world = world
	world.block(Rect2(ground - Vector2(1, 1), Vector2(2, 2)))
	host.get_node(^"Components").add_child(production)
	production.owner = host
	production.auto_step = false  # step() drives it
	production.production_completed.connect(_on_produced)
	production.item_completed.connect(_on_item_completed)
	production.production_blocked.connect(func(_scene: PackedScene) -> void: _refresh())
	production.rally_changed.connect(_on_rally_changed)
	add_child(host)  # after the owner is set, so the queue configures with the building's EntityId
	production.use_population(population, TEAM)
	production.use_economy(economy, _stock())
	# Placement is instant here, so construction completes now: the building starts providing.
	population.add(host.entity_id, TEAM, BUILDING_POPULATION, 0)
	rally_markers.markers.set_selection([host.entity_id] as Array[int])  # the one producer is always selected
	production.set_rally_target(mine_host.entity_id, GenreDemoView.from_ground(dimension, MINE_GROUND))
	_kinds[host.entity_id] = BUILDING_KIND
	host.on_command = _on_building_command
	# The HUD shows its queue and its command card at once, and group 1 brings it back.
	selection.select_ids([host.entity_id] as Array[int])
	selection.save_control_group(BUILDING_GROUP)
	_refresh()
	return true


## The clock of the console's speed, pause and step (DevConsoleCommands.register_time).
func set_time_scale(scale: float) -> void:
	time_scale = maxf(scale, 0.0)


func get_time_scale() -> float:
	return time_scale


func set_paused(value: bool) -> void:
	paused = value


func is_paused() -> bool:
	return paused


func advance_ticks(count: int) -> void:
	for i in count:
		step()


## The ground point under the mouse; next to the building's door (or the map centre) when the mouse is
## not over the ground, so `spawn` always has a place.
func cursor_ground() -> Vector2:
	var ground := GenreDemoView.screen_to_ground(dimension, get_viewport(), get_viewport().get_mouse_position())
	if ground.is_finite():
		return ground
	return BUILDING_GROUND + Vector2(0, 1.5) if building != null else Vector2.ZERO


## Makes one unit of `entry` for `team` standing at `ground`, as production does, and takes its population.
func spawn_unit(entry: CatalogEntry, team: int, ground: Vector2) -> Node:
	if entry == null or entry.scene == null:
		return null
	# The unit is a selectable host entity; the entry's scene is its look.
	var unit := _make_host(ground)
	unit.team = team
	unit.add_child(entry.scene.instantiate())
	add_child(unit)
	GenreDemoView.marker(dimension, unit, Color(0.3, 0.6, 0.9), 0.9)
	units.append(unit)
	var id: int = unit.entity_id
	unit_ids.append(id)
	_kinds[id] = entry.id
	population.add(id, team, 0, entry.population)
	# The unit's armor, then everything its team has researched so far.
	attributes.set_base_batch(PackedInt64Array([id]), attributes.get_attribute_id("armor"), PackedFloat32Array([0.0]))
	var refused := upgrades.add_entity(id, team, String(entry.id))
	if not refused.is_empty():
		push_warning("base builder: the unit got no upgrades: %s" % refused)
	_refresh()
	return unit


## The catalog entry of the produced unit.
func unit_entry() -> CatalogEntry:
	return catalog.get_entry(UNIT_ID)


## Pays for and queues one unit (the building charges the entry's cost). False when there is no
## building, the queue is full, or gold is short.
func queue_unit() -> bool:
	if production == null or not production.request_entry(unit_entry()):
		return false
	_refresh()
	return true


## Queues the armor research in the building. False when there is no building, it is owned or already
## queued, or the queue is full. The upgrade pays when it is applied, after the research completes.
func research() -> bool:
	if production == null or upgrades.is_owned(TEAM, RESEARCH_ID) or is_researching():
		return false
	if not production.request_item(RESEARCH_ID, RESEARCH_TIME):
		return false
	_refresh()
	return true


## True while the research is in the building's queue.
func is_researching() -> bool:
	if production == null:
		return false
	for i in production.get_count():
		if production.get_item(i) == RESEARCH_ID:
			return true
	return false


## The armor of the unit at `index` of `units`, as the attribute set evaluates it.
func armor_of(index: int) -> float:
	return attributes.evaluate_batch(PackedInt64Array([unit_ids[index]]), attributes.get_attribute_id("armor"))[0]


## Cancels the unit in progress; the building gives the refund back to the stock itself (its reported
## refund is 0 for a charged item). Returns the gold that came back, -1 when nothing was cancelled.
func cancel_unit() -> int:
	if production == null:
		return -1
	var before := gold()
	if production.cancel(0) < 0:
		return -1
	_refresh()
	return gold() - before


func gold() -> int:
	return economy.stock_amount(_stock(), "gold")


## Removes the oldest unit, as if it died: its population is freed and a blocked queue resumes.
func remove_unit() -> bool:
	if units.is_empty():
		return false
	var id: int = unit_ids.pop_front()
	population.remove(id)
	upgrades.remove_entity(id)
	attributes.remove_entities(PackedInt64Array([id]))
	var unit: Node = units.pop_front()
	registry.unregister(id)
	_kinds.erase(id)
	_unit_targets.erase(unit)
	_unit_harvests.erase(unit)
	_unit_timers.erase(unit)
	unit.queue_free()
	_refresh()
	return true


## Where `unit` walks to (its rally), on the ground plane; Vector2.INF when it stays put.
func move_target(unit: Node) -> Vector2:
	return _unit_targets.get(unit, Vector2.INF)


## True once `unit` reached the mine it was rallied to and harvests there.
func is_harvesting(unit: Node) -> bool:
	return _unit_harvests.has(unit)


## The ground position of `unit`.
func ground_of(unit: Node) -> Vector2:
	return GenreDemoView.to_ground(dimension, Vector2(unit.position.x, unit.position.z) if dimension == 3 else unit.position)


## One fixed step: the worker harvests on its timer, units walk to their rally (harvesters collect too)
## and the queue advances.
func step() -> void:
	if not mine.is_depleted:
		_harvest_timer += STEP
		if _harvest_timer >= HARVEST_EVERY:
			_harvest_timer -= HARVEST_EVERY
			mine.collect_into(_stock(), HARVEST_AMOUNT, _worker)
	for unit in units:
		_step_unit(unit)
	if production != null:
		production.advance(STEP)
	tick += 1
	# The upgrade's tick boundary: research that completed this step is applied (and paid) here.
	upgrades.step(tick)
	_refresh()


func _step_unit(unit: Node) -> void:
	if _unit_harvests.has(unit):
		_unit_timers[unit] = float(_unit_timers.get(unit, 0.0)) + STEP
		if _unit_timers[unit] >= HARVEST_EVERY and not mine.is_depleted:
			_unit_timers[unit] -= HARVEST_EVERY
			mine.collect_into(_stock(), HARVEST_AMOUNT, _worker)
		return
	var target: Vector2 = _unit_targets.get(unit, Vector2.INF)
	if target == Vector2.INF:
		return
	var at := ground_of(unit)
	var next := at.move_toward(target, UNIT_SPEED * STEP)
	GenreDemoView.place(dimension, unit, next)
	if next.is_equal_approx(target):
		_unit_targets.erase(unit)
		if next.distance_to(MINE_GROUND) <= MINE_PICK_RADIUS:
			_unit_harvests[unit] = true


func _make_upgrades() -> void:
	attributes = AttributeBridge.new()
	attributes.configure([{"id": 0, "key": "armor", "unit": "points", "default": 0.0, "min": 0.0, "max": 100.0}])
	upgrades = UpgradeModule.new()
	upgrades.configure(attributes, economy)
	var problem := upgrades.define({"id": String(RESEARCH_ID), "cost": {"gold": RESEARCH_COST},
		"modifiers": [{"attribute": "armor", "op": 0, "value": ARMOR_BONUS, "applies_to": String(UNIT_ID)}]})
	if not problem.is_empty():
		push_error("base builder: %s" % problem)
	upgrades.upgrade_applied.connect(_on_upgrade_applied)
	upgrades.upgrade_refused.connect(_on_upgrade_refused)


## A finished research item: the upgrade module applies (and charges) it at this step's tick boundary.
func _on_item_completed(key: StringName, _paid: Dictionary) -> void:
	upgrades.submit(TEAM, String(key))


func _on_upgrade_applied(_team: int, _id: String, _applications: int) -> void:
	_refresh()


func _on_upgrade_refused(_team: int, id: String, status: String) -> void:
	research_refusals.append(status)
	push_warning("base builder: %s refused (%s)" % [id, status])


func _make_rally_markers() -> void:
	rally_markers = RouteMarkers2D.new() if dimension == 2 else RouteMarkers3D.new()
	if dimension == 2:
		rally_markers.line_width = 3.0
		rally_markers.marker_radius = 0.4 * GenreDemoView.SCALE_2D
		rally_markers.font_size = 14
	add_child(rally_markers)


func _on_rally_changed(_rally: Dictionary) -> void:
	rally_markers.markers.set_rally(building.entity_id, production.rally_route())


func _make_vision() -> void:
	vision = VisionManager.new()
	vision.fog_size = FOG_SIZE
	add_child(vision)


func _make_hud() -> void:
	var layer := CanvasLayer.new()
	hud = HudContext.new()
	layer.add_child(hud)
	resource_bar = (load(RESOURCE_BAR_SCENE) as PackedScene).instantiate()
	resource_bar.resource_types = PackedStringArray(["gold"])
	resource_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
	resource_bar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	hud.add_child(resource_bar)
	control_group_bar = (load(CONTROL_GROUP_BAR_SCENE) as PackedScene).instantiate()
	control_group_bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 8)
	control_group_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hud.add_child(control_group_bar)
	production_queue = (load(PRODUCTION_QUEUE_SCENE) as PackedScene).instantiate()
	production_queue.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
	production_queue.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	production_queue.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hud.add_child(production_queue)
	command_card = (load(COMMAND_CARD_SCENE) as PackedScene).instantiate()
	command_card.catalog = catalog
	command_card.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 8)
	command_card.grow_horizontal = Control.GROW_DIRECTION_BOTH
	command_card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hud.add_child(command_card)
	var box := ColorRect.new()
	box.color = Color(0.4, 0.7, 1.0, 0.2)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.visible = false
	layer.add_child(box)
	selection.selection_box = box
	add_child(layer)
	hud.bind({"economy": economy, "population": population, "economy_channel": economy_channel,
		"production_channel": production_channel, "local_team": TEAM, "selection": selection,
		"commands": commands, "selection_channel": selection_channel, "catalog": catalog,
		"kind_of": func(id: int) -> StringName: return _kinds.get(id, &""), "describe_entity": _describe_entity})


## #414: the registry the hosts are entities of, the SelectionManager (box select, control groups, centring
## the camera) and, after it so it takes a targeting click first, the CommandManager the rally button uses.
func _make_selection() -> void:
	registry = EntityRegistry.new()
	add_child(registry)
	selection_channel.domain = &"selection"
	selection_channel.warn_without_listeners = false
	var focus := CameraFocus.new()
	for child in get_children():
		if child is Camera2D or child is Camera3D:
			focus.camera = child
	add_child(focus)
	selection = SelectionManager.new()
	selection.team = TEAM
	selection.selection_events = selection_channel
	selection.camera = focus
	add_child(selection)
	commands = CommandManager.new()
	commands.team = TEAM
	commands.selection_events = selection_channel
	add_child(commands)


## A command for the building (the rally button's MOVE targeting): a move sets the rally as a right click
## at that point does (on the mine: the entity rally); stop clears it.
func _on_building_command(command: String, target: Variant, _context: Dictionary) -> void:
	match command:
		"move":
			if target is Vector3:
				rally_at(Vector2(target.x, target.z))
			elif target is Vector2:
				rally_at(GenreDemoView.to_ground(dimension, target))
		"stop":
			production.clear_rally()


## What the HUD knows of an entity (#415): the building is a barracks producer; the
## footmen and the mine have no card buttons.
func _describe_entity(id: int) -> Dictionary:
	if building != null and id == building.entity_id:
		return {"kind": PRODUCER_KIND, "producer": production}
	return {}


func _make_console() -> void:
	console_overlay = DevConsoleOverlay.new()
	debug_channel.domain = &"debug"
	debug_channel.warn_without_listeners = false
	debug_channel.subscribe(func(e: GameEvent) -> void: log_console.append(e.payload["line"]))
	console_overlay.events = debug_channel
	add_child(console_overlay)
	var console := console_overlay.console
	console.local_team = TEAM
	DevConsoleCommands.register_economy(console, economy, PackedStringArray(["gold"]))
	DevConsoleCommands.register_population(console, population)
	DevConsoleCommands.register_spawn(console, catalog, spawn_unit, cursor_ground)
	DevConsoleCommands.register_vision(console, vision)
	DevConsoleCommands.register_time(console, self)
	DevConsoleCommands.register_finish(console, func() -> Array: return [production] if production != null else [])


func _make_mine() -> void:
	var host := _make_host(MINE_GROUND, false)
	mine_host = host
	_kinds[host.entity_id] = MINE_KIND
	GenreDemoView.marker(dimension, host, Color(0.9, 0.8, 0.2), 1.5)
	mine = CollectableComponent.new()
	mine.resource_type = "gold"
	mine.resource_amount = START_GOLD
	mine.channel = economy_channel
	host.add_child(mine)
	mine.owner = host
	add_child(host)
	mine.use_economy(economy)


## A host entity at `ground`: an EntityId from the registry and a `Components` node, with a
## SelectableComponent when `selectable`.
func _make_host(ground: Vector2, selectable := true) -> Node:
	var host: Node = HostNode2D.new() if dimension == 2 else HostNode3D.new()
	host.entity_id = registry.register(host)
	var components := Node.new()
	components.name = "Components"
	host.add_child(components)
	if selectable:
		var component := SelectableComponent.new()
		component.root_entity = host
		components.add_child(component)
	GenreDemoView.place(dimension, host, ground)
	return host


## The game's spawner: the unit appears on the exit cell and walks to the rally (a point: a move; the
## mine: walk there and harvest). No free cell: it waits on the building's doorstep.
func _on_produced(_scene: PackedScene, exit: Vector2, rally: Dictionary) -> void:
	var spawn := GenreDemoView.to_ground(dimension, exit) if exit != Vector2.INF else BUILDING_GROUND + Vector2(0, 1.5)
	# The unit takes the population its production reserved.
	var unit := spawn_unit(unit_entry(), TEAM, spawn)
	if rally["kind"] != ProductionComponent.RALLY_NONE and rally["position"] != Vector2.INF:
		_unit_targets[unit] = GenreDemoView.to_ground(dimension, rally["position"])
	unit_produced.emit(unit)
	_refresh()


## The team's stock: the economy keeps the handle, so the demo looks it up instead of holding it.
func _stock() -> int:
	return economy.stock_of_team(TEAM)


## Forwards the stock signal as E-05 STOCK_CHANGED, the payload a resource bar or results screen reads.
func _on_stock_changed(stock: int, type: String, amount: int, delta: int) -> void:
	economy_channel.emit(GameEvent.create(GameEvents.STOCK_CHANGED, EntityId.INVALID, EntityId.INVALID, null,
		{"team": economy.team_of_stock(stock), "type": type, "amount": amount, "delta": delta}))


func _on_population_changed(team: int, used: int, capacity: int) -> void:
	economy_channel.emit(GameEvent.create(GameEvents.POPULATION_CHANGED, EntityId.INVALID, EntityId.INVALID, null,
		{"team": team, "used": used, "capacity": capacity}))
	_refresh()


func _refresh() -> void:
	var blocked := production != null and production.is_population_blocked()
	var rally := "-"
	if production != null:
		rally = {ProductionComponent.RALLY_NONE: "none", ProductionComponent.RALLY_POINT: "point",
			ProductionComponent.RALLY_ENTITY: "mine"}[production.get_rally()["kind"]]
	var armor := "owned" if upgrades != null and upgrades.is_owned(TEAM, RESEARCH_ID) else ("researching" if is_researching() else "-")
	_label.text = "mine %d | building %s | queue %d (%.0f%%)%s | units %d (%d harvesting) | rally %s | plate armor %s | fog %s | speed %.2f%s\nB: place building  Q: queue a unit  R: research plate armor  K: remove a unit  right-click: rally (ground or mine)  drag: select  Ctrl+digit / digit: save / recall a group  `: console" % [
		mine.resource_amount if mine != null else 0,
		"yes" if building != null else "no",
		production.get_count() if production != null else 0,
		(production.get_progress() * 100.0) if production != null else 0.0,
		" population blocked" if blocked else "", units.size(), _unit_harvests.size(), rally, armor,
		"revealed" if vision != null and vision.reveal_fog else "on", time_scale, " paused" if paused else ""]


## A host takes CommandManager orders (`_on_command_issued`) through `on_command`, when it has one.
class HostNode2D extends Node2D:
	var entity_id: int = EntityId.INVALID
	var team := 0
	var on_command: Callable

	func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
		if on_command.is_valid():
			on_command.call(command, target, context)


class HostNode3D extends Node3D:
	var entity_id: int = EntityId.INVALID
	var team := 0
	var on_command: Callable

	func _on_command_issued(command: String, target: Variant, context: Dictionary) -> void:
		if on_command.is_valid():
			on_command.call(command, target, context)


## The camera SelectionManager centres on a control group (`center_on`): the 2D camera moves to the point;
## the 3D camera keeps its height and angle above it.
class CameraFocus extends Node:
	const OFFSET_3D := Vector3(0, 22, 16)
	var camera: Node

	func center_on(point: Variant) -> void:
		if camera is Camera3D and point is Vector3:
			(camera as Camera3D).position = point + OFFSET_3D
		elif camera is Camera2D and point is Vector2:
			(camera as Camera2D).position = point
