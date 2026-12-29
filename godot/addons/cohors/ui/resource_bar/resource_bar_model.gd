class_name ResourceBarModel
extends RefCounted
## What a ResourceBar shows (#412), without rendering: one item per resource type of the local team's
## stock (amount and the stock's per-type capacity) and the team's population `used / capacity`, with
## whether population holds production. `used` is everything taken: the units that exist plus what
## production reserved for the units in training (PopulationModule.used() includes reserved()), so the bar
## never shows room it does not have; the split is in get_population_tooltip().
##
## Its sources are the HudContext's modules, through their signals and events only:
## - `EconomyModule.stock_changed` for the team's stock (the stock of `HudContext.local_team`), and
##   `EconomyModule.stock_capacity_changed` for its capacity, so a new storage limit shows at once (#493);
## - `PopulationModule.population_changed` for the local team;
## - the context's `production_channel`: PRODUCTION_BLOCKED marks a producer as held by population, and
##   PRODUCTION_STARTED, PRODUCTION_COMPLETED or a PRODUCTION_CANCELLED of its head item (index 0) from it
##   releases it. With
##   `HudContext.team_of` set, only the local team's producers count.
## bind() reads the current amounts once; after that nothing is read until a signal or an event says so.
##
## Items: the `types` given to bind() come first, in order, shown at 0 until they change; any other type
## the stock changes joins at the end.

## One item's amount (or the capacity shown with it) changed.
signal item_changed(index: int)
## An item was added or the list was rebuilt (bind()).
signal items_changed
## The population numbers or the blocked state changed.
signal population_updated

var context: HudContext

var _types: PackedStringArray = []
var _amounts: PackedInt32Array = []
var _capacity := -1
var _used := 0
var _reserved := 0
var _population_capacity := 0
var _blocked := {} # producer entity id -> true, while its head item waits for population
var _economy: EconomyModule
var _population: PopulationModule
var _channel: EventChannel


## Binds to `hud` (null unbinds) with `types` listed first. Reads the current amounts and population
## once. Returns false, with HudContext.require's warning, when the context has no economy (the bar then
## shows only the population) or, with `show_population`, no population module.
func bind(hud: HudContext, types: PackedStringArray, show_population := true, widget := "ResourceBar") -> bool:
	release()
	context = hud
	_types = types.duplicate()
	_amounts.resize(_types.size())
	_amounts.fill(0)
	_capacity = -1
	_used = 0
	_reserved = 0
	_population_capacity = 0
	_blocked.clear()
	if hud == null:
		items_changed.emit()
		population_updated.emit()
		return false
	var needs: Array[StringName] = [&"economy"]
	if show_population:
		needs.append(&"population")
	var ok := hud.require(widget, needs)
	_economy = hud.economy
	if _economy != null:
		_economy.stock_changed.connect(_on_stock_changed)
		_economy.stock_capacity_changed.connect(_on_stock_capacity_changed)
		var stock := _economy.stock_of_team(hud.local_team)
		if stock >= 0:
			for i in _types.size():
				_amounts[i] = _economy.stock_amount(stock, _types[i])
			_read_capacity(stock)
	if show_population:
		_population = hud.population
	if _population != null:
		_population.population_changed.connect(_on_population_changed)
		_used = _population.used(hud.local_team)
		_reserved = _population.reserved(hud.local_team)
		_population_capacity = _population.capacity(hud.local_team)
	_channel = hud.production_channel
	if _channel != null:
		_channel.subscribe(_on_production_event)
	items_changed.emit()
	population_updated.emit()
	return ok


## Disconnects from every source; the state stays as it was.
func release() -> void:
	if _economy != null and _economy.stock_changed.is_connected(_on_stock_changed):
		_economy.stock_changed.disconnect(_on_stock_changed)
	if _economy != null and _economy.stock_capacity_changed.is_connected(_on_stock_capacity_changed):
		_economy.stock_capacity_changed.disconnect(_on_stock_capacity_changed)
	if _population != null and _population.population_changed.is_connected(_on_population_changed):
		_population.population_changed.disconnect(_on_population_changed)
	if _channel != null:
		_channel.unsubscribe(_on_production_event)
	_economy = null
	_population = null
	_channel = null
	context = null


func item_count() -> int:
	return _types.size()


func get_type(index: int) -> String:
	return _types[index]


## The index of `type`, or -1 when it is not shown.
func index_of(type: String) -> int:
	return _types.find(type)


func get_amount(index: int) -> int:
	return _amounts[index]


## The stock's per-type capacity, or -1 when it is unlimited or unknown.
func get_capacity() -> int:
	return _capacity


## "120", or "120 / 500" when the stock has a capacity.
func get_amount_text(index: int) -> String:
	if _capacity < 0:
		return str(_amounts[index])
	return "%d / %d" % [_amounts[index], _capacity]


## True when the bar shows population (the context has a population module).
func has_population() -> bool:
	return _population != null


## Everything taken: units in use plus the population reserved for units in training.
func get_population_used() -> int:
	return _used


## The part of get_population_used() reserved by production for units in training.
func get_population_reserved() -> int:
	return _reserved


func get_population_capacity() -> int:
	return _population_capacity


## "3 / 10".
func get_population_text() -> String:
	return "%d / %d" % [_used, _population_capacity]


## "6 in use, 2 in training", with "; production waits for population" while it is blocked.
func get_population_tooltip() -> String:
	var text := "%d in use, %d in training" % [_used - _reserved, _reserved]
	return text + "; production waits for population" if is_population_blocked() else text


## True while a producer of the local team waits for population (#343); the bar highlights it.
func is_population_blocked() -> bool:
	return not _blocked.is_empty()


func _read_capacity(stock: int) -> void:
	_capacity = _shown_capacity(_economy.stock_capacity(stock))


static func _shown_capacity(capacity: int) -> int:
	return -1 if capacity < 0 or capacity == 2147483647 else capacity


## The capacity is shown on every item, so a change rebuilds them all. The current capacity is read
## instead of the payload, so a listener that changes it again while this signal is delivered cannot
## leave an older value shown.
func _on_stock_capacity_changed(stock: int, _payload: int) -> void:
	if context == null or stock != _economy.stock_of_team(context.local_team):
		return
	var shown := _shown_capacity(_economy.stock_capacity(stock))
	if shown == _capacity:
		return
	_capacity = shown
	items_changed.emit()


func _on_stock_changed(stock: int, type: String, amount: int, _delta: int) -> void:
	if context == null or stock != _economy.stock_of_team(context.local_team):
		return
	var capacity := _capacity
	_read_capacity(stock)
	var index := _types.find(type)
	if index < 0:
		_types.append(type)
		_amounts.append(amount)
		items_changed.emit()
		return
	if _amounts[index] == amount and capacity == _capacity:
		return
	_amounts[index] = amount
	if capacity != _capacity:
		items_changed.emit()
	else:
		item_changed.emit(index)


func _on_population_changed(team: int, used: int, capacity: int) -> void:
	if context == null or team != context.local_team:
		return
	# The signal carries the total; the reserved part is read now, in answer to it.
	var reserved := _population.reserved(team)
	if used == _used and capacity == _population_capacity and reserved == _reserved:
		return
	_used = used
	_reserved = reserved
	_population_capacity = capacity
	population_updated.emit()


func _on_production_event(event: GameEvent) -> void:
	var producer := event.subject
	match event.name:
		GameEvents.PRODUCTION_BLOCKED:
			if _blocked.has(producer) or not _is_local(producer):
				return
			_blocked[producer] = true
		GameEvents.PRODUCTION_STARTED, GameEvents.PRODUCTION_COMPLETED:
			if not _blocked.erase(producer):
				return
		GameEvents.PRODUCTION_CANCELLED:
			# Only the head item can be the one that waits; cancelling one behind it keeps the hold.
			if int(event.payload.get("index", 0)) != 0 or not _blocked.erase(producer):
				return
		_:
			return
	population_updated.emit()


func _is_local(entity: int) -> bool:
	if context == null:
		return false
	if not context.team_of.is_valid():
		return true
	return int(context.team_of.call(entity)) == context.local_team
