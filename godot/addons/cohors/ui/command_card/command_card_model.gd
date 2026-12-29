class_name CommandCardModel
extends RefCounted
## What a CommandCard shows (#415), without rendering: a fixed grid (`columns` x `rows`, default 5 x 3) of
## CommandCardButtons for the current selection, from three sources:
## - **orders** (CommandCardOrder, CommandCardOrder.defaults() without any): those every selected entity
##   takes, by the "orders" of `HudContext.describe_entity`. They need `commands` (a CommandManager).
## - **abilities**: the slots `AbilityRuntimeBridge.get_slots` lists for the selected entities of the
##   leading kind (see below), one button per ability id; passive slots get none. Each shows the cooldown
##   (a fraction for the sweep) and the charges of the entity that would cast it: the first one, in
##   selection order, whose slot is ready and who is not casting, else one not casting with the least
##   cooldown left. A Catalog entry of kind ABILITY with the ability's id gives its name, icon, hotkey and
##   cell. Entity- and point-targeted abilities need `commands`: without it they get no button.
## - **production**: the UNIT, BUILDING and UPGRADE entries of the `catalog` every selected producer makes
##   (CatalogEntry.is_made_by(ProductionComponent.producer_kind); an empty producer_kind makes nothing
##   here). Shown only when every selected entity has a "producer". Pressing one queues it on the selected
##   producer with the fewest items (selection order breaks ties): request_entry() for a unit or building,
##   request_item(id, time, total cost, population, cost) for an upgrade (the producer charges it after
##   use_economy(); its item_completed hands the charge over as `paid`).
##
## **Mixed selections** (several kinds, by `describe_entity` "kind"): the card shows what the kinds share
## (the orders all of them take, the production items all the producers make) plus the abilities of the
## leading kind: the most numerous one, and of two as numerous the one selected first.
##
## **Cells and hotkeys** come from the order or the entry (`cell`, `card_cell`; `hotkey`). A button whose
## cell is unset, outside the grid or taken goes to the first free cell, scanning from its source's home
## row (orders 0, abilities 1, production 2) and wrapping; a button with no free cell is left out. Buttons
## are listed in cell order (row by row). Two buttons with the same hotkey, a taken cell and a left-out
## button are conflicts: get_conflicts() lists them and each warns once. press_hotkey() presses the first
## button with the key. Catalog validation reports entries of one producer kind that share a hotkey or a cell.
##
## **Disabled state** with the reason (CommandCardButton.reason, in its tooltip). Production, first failing:
## a requirement (`HudContext.requirements`: RequirementModule.check of the entry id against
## `requirement_context(local_team)`; the reason lists RequirementModule.explain's failures, e.g. "Requires
## Barracks"), resources (the producer's can_pay(); "Not enough gold: 40 needed, 10 in stock"), population
## (`population`: the entry's population over capacity - used), and a full queue. An ability is disabled
## while its caster is casting, while it cools down or has no charge left. Orders are always enabled.
##
## **Acting**: a button that needs a target starts CommandManager.begin_targeting (MOVE, ATTACK_MOVE, an
## ability aimed at an entity or a point, with payload slot, target_kind and owner); the others act at once:
## issue_stop(), issue_hold(input_policy()), AbilityRuntimeBridge.submit for an untargeted ability, or the
## producer's request.
##
## **Updates**, from signals and events only: SELECTION_CHANGED on `selection_channel` rebuilds the card;
## an entity of the selection that is destroyed (ENTITY_DESTROYED on `combat_channel`), despawned
## (ENTITY_DESPAWNED on `entity_channel`) or whose producer leaves the tree is dropped from it. The stock
## (`stock_changed`), the population (`population_changed`) and the producers' queue signals update the
## enabled states; `AbilityRuntimeBridge.ticked` updates the abilities' cooldowns and charges. Requirement
## contexts and ability grants have no signal: call refresh() when they change.

## The buttons were rebuilt (another selection, refresh()).
signal buttons_changed
## One button's enabled state, reason, cooldown or charges changed.
signal button_changed(index: int)

const DEFAULT_COLUMNS := 5
const DEFAULT_ROWS := 3
## The row a source's buttons without a cell start from.
const HOME_ROWS := {CommandCardButton.Source.ORDER: 0, CommandCardButton.Source.ABILITY: 1, CommandCardButton.Source.PRODUCTION: 2}
## The queue signals of a selected producer that change what its buttons show, with their argument counts.
const PRODUCER_SIGNALS := {&"production_queued": 2, &"production_started": 1, &"production_completed": 3,
	&"production_cancelled": 2, &"item_completed": 2, &"item_cancelled": 2, &"queue_reset": 0}
const PRODUCTION_KINDS: Array[int] = [CatalogEntry.Kind.UNIT, CatalogEntry.Kind.BUILDING, CatalogEntry.Kind.UPGRADE]

var context: HudContext
var catalog: Catalog
var columns := DEFAULT_COLUMNS
var rows := DEFAULT_ROWS
## Every conflict message that warned, so each warns once.
var warnings: PackedStringArray = []

var _orders: Array[CommandCardOrder] = []
var _buttons: Array[CommandCardButton] = []
var _selection: Array[int] = []
var _leading_kind: StringName = &""
var _conflicts: PackedStringArray = []
var _producers: Array[ProductionComponent] = [] # the selected producers, in selection order
var _producer_ids := {} # ProductionComponent -> its entity id
var _producer_connections := {} # ProductionComponent -> {signal name: the Callable connected to it}
var _casters := {} # ability CommandCardButton -> Array of [owner, slot] of the leading kind's members
var _full := {} # ability CommandCardButton -> [cooldown_ticks, max_charges]
var _owner := {} # ability CommandCardButton -> [owner, slot] that a press casts
var _producer_for := {} # production CommandCardButton -> ProductionComponent a press queues on
var _warned := {}
var _widget := "CommandCard"
var _bound := {} # what bind() connected: "selection" -> EventChannel, ...


## Binds to `hud` (null unbinds) with the `card_catalog`'s production and ability entries (null: the context's
## `catalog`, #413) and the
## `card_orders` (empty: CommandCardOrder.defaults()). Reads the current selection once (the context's
## SelectionManager, else its CommandManager). Returns false, with HudContext.require's warning, when the
## context has no selection_channel; the card then shows what it can. Without `commands` the card shows no
## order and no targeted ability, and warns once when the selection takes an order.
func bind(hud: HudContext, card_catalog: Catalog, card_orders: Array[CommandCardOrder] = [], card_columns := DEFAULT_COLUMNS,
		card_rows := DEFAULT_ROWS, widget := "CommandCard") -> bool:
	release()
	context = hud
	catalog = card_catalog if card_catalog != null or hud == null else hud.catalog
	_orders = card_orders.duplicate() if not card_orders.is_empty() else CommandCardOrder.defaults()
	columns = maxi(card_columns, 1)
	rows = maxi(card_rows, 1)
	_selection.clear()
	if hud == null:
		_rebuild()
		return false
	_widget = widget
	var ok := hud.require(widget, [&"selection_channel"] as Array[StringName])
	_subscribe(&"selection", hud.selection_channel, _on_selection_event)
	_subscribe(&"combat", hud.combat_channel, _on_lifecycle_event)
	_subscribe(&"entity", hud.entity_channel, _on_lifecycle_event)
	if hud.economy != null:
		hud.economy.stock_changed.connect(_on_stock_changed)
		_bound[&"economy"] = hud.economy
	if hud.population != null:
		hud.population.population_changed.connect(_on_population_changed)
		_bound[&"population"] = hud.population
	if hud.abilities != null:
		hud.abilities.ticked.connect(_on_abilities_ticked)
		_bound[&"abilities"] = hud.abilities
	if hud.selection != null:
		_selection = hud.selection.get_selected_ids()
	elif hud.commands != null:
		_selection = hud.commands.get_selection()
	_rebuild()
	return ok


## Disconnects from every source and every producer; the buttons stay as they were.
func release() -> void:
	for key: StringName in [&"selection", &"combat", &"entity"]:
		if _bound.has(key):
			(_bound[key] as EventChannel).unsubscribe(_on_selection_event if key == &"selection" else _on_lifecycle_event)
	if _bound.has(&"economy") and is_instance_valid(_bound[&"economy"]):
		_bound[&"economy"].stock_changed.disconnect(_on_stock_changed)
	if _bound.has(&"population") and is_instance_valid(_bound[&"population"]):
		_bound[&"population"].population_changed.disconnect(_on_population_changed)
	if _bound.has(&"abilities") and is_instance_valid(_bound[&"abilities"]):
		_bound[&"abilities"].ticked.disconnect(_on_abilities_ticked)
	_bound.clear()
	_drop_producers()
	context = null


## Shows the card of `ids` (what SELECTION_CHANGED does).
func set_selection(ids: Array[int]) -> void:
	_selection = ids.duplicate()
	_rebuild()


## Builds the card again: after the requirement context or the ability grants changed (they have no signal).
func refresh() -> void:
	_rebuild()


func get_selection() -> Array[int]:
	return _selection.duplicate()


## The kind whose abilities the card shows: the most numerous of the selection, ties to the first selected.
func get_leading_kind() -> StringName:
	return _leading_kind


func button_count() -> int:
	return _buttons.size()


func get_button(index: int) -> CommandCardButton:
	return _buttons[index]


## The button in `cell`, or null when the cell is empty.
func get_button_at(cell: Vector2i) -> CommandCardButton:
	for button in _buttons:
		if button.cell == cell:
			return button
	return null


## The index of the button with `id` (an order, ability or entry id), or -1.
func index_of(id: StringName) -> int:
	for i in _buttons.size():
		if _buttons[i].id == id:
			return i
	return -1


## The index of `button`, or -1 when the card no longer shows it.
func index_of_button(button: CommandCardButton) -> int:
	return _buttons.find(button)


## The index of the first button with `key`, or -1.
func index_of_hotkey(key: Key) -> int:
	if key == KEY_NONE:
		return -1
	for i in _buttons.size():
		if _buttons[i].hotkey == key:
			return i
	return -1


## The conflicts of the card shown: shared hotkeys, taken cells, buttons with no free cell.
func get_conflicts() -> PackedStringArray:
	return _conflicts.duplicate()


## Presses the button at `index`: starts targeting, or acts at once (see the class notes). False when it is
## disabled (its state is read again first) or the action was refused.
func press(index: int) -> bool:
	if index < 0 or index >= _buttons.size() or context == null:
		return false
	_update_states(true)
	var button := _buttons[index]
	if not button.enabled:
		return false
	var commands := context.commands
	match button.source:
		CommandCardButton.Source.ORDER:
			if commands == null:
				return false
			if button.targeted:
				return commands.begin_targeting(button.order_type)
			if button.order_type == Command.STOP:
				return not commands.issue_stop().is_empty()
			return not commands.issue_hold(commands.input_policy()).is_empty()
		CommandCardButton.Source.ABILITY:
			var caster: Array = _owner.get(button, [])
			if caster.is_empty() or context.abilities == null:
				return false
			if button.targeted:
				return commands != null and commands.begin_targeting(Command.ABILITY,
					{"slot": caster[1], "target_kind": button.target_kind, "owner": caster[0]})
			context.abilities.submit(caster[0], caster[1], button.target_kind, EntityId.INVALID, 0.0, 0.0)
			return true
		CommandCardButton.Source.PRODUCTION:
			var producer: ProductionComponent = _producer_for.get(button)
			if producer == null or not is_instance_valid(producer):
				return false
			var entry := button.entry
			var queued := producer.request_item(entry.id, entry.time, entry.total_cost(), entry.population, entry.cost) \
				if entry.kind == CatalogEntry.Kind.UPGRADE else producer.request_entry(entry)
			_update_states(true)
			return queued
	return false


## Presses the first button with `key`. False when there is none or press() refused.
func press_hotkey(key: Key) -> bool:
	return press(index_of_hotkey(key))


func _subscribe(key: StringName, channel: EventChannel, handler: Callable) -> void:
	if channel != null:
		channel.subscribe(handler)
		_bound[key] = channel


func _rebuild() -> void:
	_drop_producers()
	_buttons.clear()
	_conflicts.clear()
	_casters.clear()
	_full.clear()
	_owner.clear()
	_producer_for.clear()
	_leading_kind = &""
	if context == null or _selection.is_empty():
		buttons_changed.emit()
		return
	var infos: Array[Dictionary] = []
	var counts := {} # kind -> count, in first-selected order
	for id in _selection:
		var info := _describe(id)
		infos.append(info)
		var kind := StringName(str(info.get("kind", "")))
		counts[kind] = int(counts.get(kind, 0)) + 1
	var best := 0
	for kind: StringName in counts:
		if counts[kind] > best:  # strictly more: of two as numerous, the one selected first leads
			best = counts[kind]
			_leading_kind = kind
	_add_orders(infos)
	_add_abilities(infos)
	_add_production(infos)
	_place()
	_find_hotkey_conflicts()
	_update_states(false)
	for message in _conflicts:
		if not _warned.has(message):
			_warned[message] = true
			warnings.append(message)
			push_warning("CommandCard: %s." % message)
	buttons_changed.emit()


func _describe(id: int) -> Dictionary:
	if context.describe_entity.is_valid():
		var info: Variant = context.describe_entity.call(id)
		if info is Dictionary:
			return info
	return {}


func _add_orders(infos: Array[Dictionary]) -> void:
	for definition in _orders:
		if definition == null:
			continue
		var shared := true
		for info in infos:
			if not _takes(info, definition.order):
				shared = false
				break
		if not shared:
			continue
		if context.commands == null:
			context.require(_widget, [&"commands"] as Array[StringName])
			return
		var button := CommandCardButton.new()
		button.id = definition.order
		button.source = CommandCardButton.Source.ORDER
		button.label = definition.display_name if not definition.display_name.is_empty() else String(definition.order).capitalize()
		button.icon = definition.icon
		button.hotkey = definition.hotkey
		button.cell = definition.cell
		button.order_type = definition.order
		button.targeted = definition.is_targeted()
		_buttons.append(button)


static func _takes(info: Dictionary, order: StringName) -> bool:
	var orders: Variant = info.get("orders", [])
	if not orders is Array:
		return false
	for item: Variant in orders:
		if StringName(str(item)) == order:
			return true
	return false


func _add_abilities(infos: Array[Dictionary]) -> void:
	var abilities := context.abilities
	if abilities == null:
		return
	var by_id := {} # ability id -> button, in first-seen order
	for i in _selection.size():
		if StringName(str(infos[i].get("kind", ""))) != _leading_kind:
			continue
		var member := _selection[i]
		for slot: Dictionary in abilities.get_slots(member):
			if slot["passive"]:
				continue
			var ability_id := StringName(str(slot["ability_id"]))
			var target_kind: int = slot["target_kind"]
			if (target_kind == Command.ABILITY_TARGET_ENTITY or target_kind == Command.ABILITY_TARGET_POINT) \
					and context.commands == null:
				# Aiming needs a CommandManager: no button that would do nothing (the warning says why).
				context.require(_widget, [&"commands"] as Array[StringName])
				continue
			var button: CommandCardButton = by_id.get(ability_id)
			if button == null:
				button = CommandCardButton.new()
				button.id = ability_id
				button.source = CommandCardButton.Source.ABILITY
				button.order_type = Command.ABILITY
				button.target_kind = target_kind
				button.targeted = button.target_kind == Command.ABILITY_TARGET_ENTITY or button.target_kind == Command.ABILITY_TARGET_POINT
				button.label = String(ability_id).capitalize()
				button.cell = Vector2i(-1, -1)
				var entry := catalog.get_entry(ability_id) if catalog != null else null
				if entry != null and entry.kind == CatalogEntry.Kind.ABILITY:
					button.entry = entry
					button.label = entry.display_name if not entry.display_name.is_empty() else button.label
					button.icon = entry.icon
					button.hotkey = entry.hotkey
					button.cell = entry.card_cell
				by_id[ability_id] = button
				_casters[button] = []
				_full[button] = [int(slot.get("cooldown_ticks", 0)), int(slot.get("max_charges", 0))]
				_buttons.append(button)
			(_casters[button] as Array).append([member, int(slot["slot"])])


func _add_production(infos: Array[Dictionary]) -> void:
	# Every selected producer is followed (its queue, its leaving the tree), even in a mixed selection; the
	# production buttons need every selected entity to be one.
	var producers: Array[ProductionComponent] = []
	var all_producers := true
	for i in infos.size():
		var producer: Variant = infos[i].get("producer")
		if not is_instance_valid(producer) or not producer is ProductionComponent:
			all_producers = false
			continue
		producers.append(producer)
		_follow_producer(producer, _selection[i])
	if not all_producers or producers.is_empty():
		_producers.clear()
		return
	if catalog == null:
		return
	for entry in catalog.entries:
		if entry == null or not entry.kind in PRODUCTION_KINDS:
			continue
		var shared := true
		for producer in producers:
			if producer.producer_kind.is_empty() or not entry.is_made_by(producer.producer_kind):
				shared = false
				break
		if not shared:
			continue
		var button := CommandCardButton.new()
		button.id = entry.id
		button.source = CommandCardButton.Source.PRODUCTION
		button.entry = entry
		button.label = entry.display_name if not entry.display_name.is_empty() else String(entry.id).capitalize()
		button.icon = entry.icon
		button.hotkey = entry.hotkey
		button.cell = entry.card_cell
		_buttons.append(button)


## Connects to `producer`'s queue signals and tree_exiting once, for entity `id`.
func _follow_producer(producer: ProductionComponent, id: int) -> void:
	if _producer_ids.has(producer):
		return
	_producer_ids[producer] = id
	_producers.append(producer)
	var connected := {}
	for signal_name: StringName in PRODUCER_SIGNALS:
		var handler := _on_producer_changed.unbind(PRODUCER_SIGNALS[signal_name]) if PRODUCER_SIGNALS[signal_name] > 0 \
			else _on_producer_changed
		producer.connect(signal_name, handler)
		connected[signal_name] = handler
	var exiting := _on_producer_exiting.bind(producer)
	producer.tree_exiting.connect(exiting)
	connected[&"tree_exiting"] = exiting
	_producer_connections[producer] = connected


func _place() -> void:
	var taken := {} # cell -> button
	var autos: Array[CommandCardButton] = []
	for button in _buttons:
		var cell := button.cell
		if cell.x < 0 or cell.y < 0:
			autos.append(button)
		elif cell.x >= columns or cell.y >= rows:
			_conflicts.append("%s: the cell %s is outside the %d x %d card" % [button.label, cell, columns, rows])
			autos.append(button)
		elif taken.has(cell):
			_conflicts.append("%s: the cell %s is taken by %s" % [button.label, cell, (taken[cell] as CommandCardButton).label])
			autos.append(button)
		else:
			taken[cell] = button
	for button in autos:
		var home: int = mini(HOME_ROWS[button.source], rows - 1)
		var placed := false
		for r in rows:
			var row := (home + r) % rows
			for column in columns:
				var cell := Vector2i(column, row)
				if not taken.has(cell):
					button.cell = cell
					taken[cell] = button
					placed = true
					break
			if placed:
				break
		if not placed:
			_conflicts.append("%s: no free cell on the %d x %d card" % [button.label, columns, rows])
			_buttons.erase(button)
	_buttons.sort_custom(func(a: CommandCardButton, b: CommandCardButton) -> bool:
		return a.cell.y < b.cell.y or (a.cell.y == b.cell.y and a.cell.x < b.cell.x))


func _find_hotkey_conflicts() -> void:
	var first := {} # key -> button
	for button in _buttons:
		if button.hotkey == KEY_NONE:
			continue
		if first.has(button.hotkey):
			_conflicts.append("the hotkey %s is used by %s and %s" % [button.get_hotkey_text(), (first[button.hotkey] as CommandCardButton).label, button.label])
		else:
			first[button.hotkey] = button


## Reads every button's state again; with `emit`, signals each button that changed. With `abilities_only`,
## only the ability buttons are read (an ability tick).
func _update_states(emit: bool, abilities_only := false) -> void:
	for i in _buttons.size():
		var button := _buttons[i]
		if abilities_only and button.source != CommandCardButton.Source.ABILITY:
			continue
		var enabled := button.enabled
		var reason := button.reason
		var cooldown := button.cooldown
		var charges := button.charges
		match button.source:
			CommandCardButton.Source.ORDER:
				button.enabled = true
				button.reason = ""
			CommandCardButton.Source.ABILITY:
				_ability_state(button)
			CommandCardButton.Source.PRODUCTION:
				_production_state(button)
		if emit and (enabled != button.enabled or reason != button.reason or cooldown != button.cooldown or charges != button.charges):
			button_changed.emit(i)


func _ability_state(button: CommandCardButton) -> void:
	var abilities := context.abilities if context != null else null
	var full: Array = _full[button]
	var cooldown_ticks: int = full[0]
	var max_charges: int = full[1]
	var best: Array = []
	var best_cooldown := 0
	var best_charges := 0
	var best_casting := false
	if abilities != null:
		for caster: Array in _casters[button]:
			var remaining: int = abilities.get_cooldown_remaining(caster[0], caster[1])
			var left: int = abilities.get_charges(caster[0], caster[1])
			# A caster in the middle of a cast is busy: the runtime would refuse it.
			var casting: bool = abilities.is_casting(caster[0])
			var ready := not casting and remaining <= 0 and (max_charges <= 0 or left > 0)
			if best.is_empty() or ready or (best_casting and not casting) or (casting == best_casting and remaining < best_cooldown):
				best = caster
				best_cooldown = remaining
				best_charges = left
				best_casting = casting
			if ready:
				break
	_owner[button] = best
	button.cooldown = clampf(float(best_cooldown) / cooldown_ticks, 0.0, 1.0) if cooldown_ticks > 0 else 0.0
	button.charges = best_charges if max_charges > 0 else -1
	if best.is_empty():
		button.enabled = false
		button.reason = "No caster"
	elif best_casting:
		button.enabled = false
		button.reason = "Casting"
	elif best_cooldown > 0:
		button.enabled = false
		button.reason = "Cooling down"
	elif max_charges > 0 and best_charges <= 0:
		button.enabled = false
		button.reason = "No charges left"
	else:
		button.enabled = true
		button.reason = ""


func _production_state(button: CommandCardButton) -> void:
	var entry := button.entry
	# The producer a press queues on: the one with the fewest items that has room, in selection order.
	var producer: ProductionComponent = null
	for candidate in _producers:
		if not is_instance_valid(candidate) or candidate.is_full():
			continue
		if producer == null or candidate.get_count() < producer.get_count():
			producer = candidate
	_producer_for[button] = producer
	button.reason = _requirement_reason(entry)
	if button.reason.is_empty() and producer != null and not producer.can_pay(entry.cost):
		button.reason = _resource_reason(entry)
	if button.reason.is_empty():
		button.reason = _population_reason(entry)
	if button.reason.is_empty() and producer == null:
		button.reason = "Queue full"
	button.enabled = button.reason.is_empty()


func _requirement_reason(entry: CatalogEntry) -> String:
	var requirements := context.requirements
	if requirements == null or entry.requires.is_empty():
		return ""
	var requirement_context := {}
	if context.requirement_context.is_valid():
		var value: Variant = context.requirement_context.call(context.local_team)
		if value is Dictionary:
			requirement_context = value
	if requirements.check(String(entry.id), requirement_context)["passed"]:
		return ""
	var explained: Dictionary = requirements.explain(String(entry.id), requirement_context)
	var needs := PackedStringArray()
	for failure: Dictionary in explained.get("failures", []):
		var key := String(failure.get("key", ""))
		var code := String(failure.get("code", ""))
		match code:
			"not_unlocked", "flag_not_set":
				var required := catalog.get_entry(StringName(key)) if catalog != null else null
				needs.append(required.display_name if required != null and not required.display_name.is_empty() else key)
			"value_below_threshold":
				needs.append("more %s" % key)
			_:
				needs.append(code if key.is_empty() else "%s (%s)" % [key, code])
	if needs.is_empty():
		return "Not available (%s)" % explained.get("status", "failed")
	return "Requires %s" % ", ".join(needs)


func _resource_reason(entry: CatalogEntry) -> String:
	var economy := context.economy
	var stock := economy.stock_of_team(context.local_team) if economy != null else -1
	if stock < 0:
		return "Not enough resources"
	var short := PackedStringArray()
	for type: String in entry.cost:
		var have := economy.stock_amount(stock, type)
		if have < entry.cost[type]:
			short.append("%s: %d needed, %d in stock" % [type, entry.cost[type], have])
	return "Not enough %s" % "; ".join(short) if not short.is_empty() else "Not enough resources"


func _population_reason(entry: CatalogEntry) -> String:
	var population := context.population
	if population == null or entry.population <= 0 or entry.kind != CatalogEntry.Kind.UNIT:
		return ""
	var team := context.local_team
	var free := population.capacity(team) - population.used(team)
	if entry.population <= free:
		return ""
	return "Not enough population: %d needed, %d free" % [entry.population, maxi(free, 0)]


func _drop_producers() -> void:
	for producer: Object in _producer_connections:
		if not is_instance_valid(producer):
			continue
		var connected: Dictionary = _producer_connections[producer]
		for signal_name: StringName in connected:
			if producer.is_connected(signal_name, connected[signal_name]):
				producer.disconnect(signal_name, connected[signal_name])
	_producer_connections.clear()
	_producers.clear()
	_producer_ids.clear()


func _remove(id: int) -> void:
	if not id in _selection:
		return
	_selection.erase(id)
	_rebuild()


func _on_selection_event(event: GameEvent) -> void:
	if event.name != GameEvents.SELECTION_CHANGED:
		return
	var ids: Array[int] = []
	ids.assign(event.payload.get("selected", []))
	set_selection(ids)


func _on_lifecycle_event(event: GameEvent) -> void:
	if event.name == GameEvents.ENTITY_DESTROYED or event.name == GameEvents.ENTITY_DESPAWNED:
		_remove(event.subject)


func _on_producer_exiting(producer: ProductionComponent) -> void:
	_remove(int(_producer_ids.get(producer, EntityId.INVALID)))


func _on_producer_changed() -> void:
	_update_states(true)


func _on_stock_changed(_stock: int, _type: String, _amount: int, _delta: int) -> void:
	_update_states(true)


func _on_population_changed(_team: int, _used: int, _capacity: int) -> void:
	_update_states(true)


func _on_abilities_ticked(_tick: int) -> void:
	_update_states(true, true)
