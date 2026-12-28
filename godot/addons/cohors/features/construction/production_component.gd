@tool
@icon("res://addons/cohors/icons/production.svg")
extends BaseComponent
class_name ProductionComponent
## Production queue of one building (C-18, M6-05). Replaces QueueComponent and ConstructionManager.
##
## The rules live in the C# ProductionModel; this node only holds what each queued item means (a
## PackedScene) and forwards the E-06 events. It never instantiates anything: when `production_completed`
## fires, the listener (your game) spawns the unit. The completion carries where (#344):
##
## - `exit`: the first free cell around the building's footprint, asked of `placement_world` (the same
##   adapter object ConstructionBridge takes: `query(outline: PackedVector2Array) -> int`, 0 = free).
##   The search is for the finished item's scene: a world that also has
##   `query_exit(outline: PackedVector2Array, scene: PackedScene) -> int` is asked that instead (#504).
##   Rings of `exit_cell_size` cells around `footprint_size` are tried from the inside out; within a ring
##   the cell nearest the rally point comes first (else the +Y side), ties in ring order. Vector2.INF
##   when every cell of `exit_search_rings` rings is blocked. Without a world every cell counts as free.
## - `rally`: a copy of the rally point (see get_rally()): none, a ground position, or an entity target.
##   The listener moves the unit to a point rally, or follows/harvests an entity rally.
##
## Positions are on the ground plane, as everywhere in the framework: (x, y) in 2D, (x, z) in 3D. The
## footprint is axis-aligned and centred on the owner's position.
##
## Rally input: CommandManager turns the `command` action (right-click) into MOVE / FOLLOW / ATTACK for
## the selection; a selected producer forwards it to apply_command(), which sets the rally (BuildingEntity
## does this in its `_on_command_issued`). RouteMarkers draws a selected producer's rally as a waypoint.
##
## Time: by default (`auto_step`) the node advances in _physics_process with the physics step. Call
## follow_simulation(driver) to advance from the simulation tick instead (a fixed step per tick, never
## the frame delta); while it follows a driver, _physics_process does not advance it, so it never
## advances twice. Turn `auto_step` off to call advance() yourself from your own fixed tick: then
## neither path advances it. All of them call the same ProductionModel.advance, so the rules are identical.
##
## Cancel refunds nothing unless `cancel_refund_fraction` > 0; the refund is only reported
## (`production_cancelled`), the listener applies it to its economy.
##
## Population (#343): after use_population(module, team), an item queued with a `population` cost
## reserves it from the PopulationModule when it would start. If it does not fit, the queue holds
## (`production_blocked`, is_population_blocked()) and starts it on the first advance that fits. Cancel
## releases the reservation; completion releases it right before `production_completed`, so the
## listener adds the spawned unit to the module in its place. Freeing the component releases it too.
##
## Catalog entries (#405): request_entry(entry) queues a CatalogEntry with its own time, population and
## scene, if `producer_kind` is one of the entry's producer_kinds (an empty producer_kind takes any
## entry). After use_economy(economy, stock) it also charges the entry's cost from the EconomyModule
## stock first (nothing is queued if the stock cannot pay all of it), and a cancel gives
## floor(amount * cancel_refund_fraction) of each type back to that stock itself. The component is then
## the only refunder: cancel() returns, and production_cancelled reports, a refund of 0 for a charged
## item, so a listener that pays out `refund` never pays it twice. use_population() (and the queue
## reconfiguring in _ready) drops queued items and gives their charges back in full. Freeing the
## component refunds nothing: a destroyed building loses what it had paid for. request() items are
## never charged: their listener pays and refunds, as before.
##
## Items that are not scenes (#444): request_item(key) queues research, an upgrade or any other job by a
## key of your own, in the same queue, with the same time, progress, population, cancel and E-06 events
## (their `kind` is the key). production_queued, production_started, production_progress and
## production_blocked fire for them with a null scene (get_item(index) gives the key); instead of
## production_completed and production_cancelled they fire item_completed and item_cancelled with the
## key, so a spawning listener never sees them. Research: connect item_completed to UpgradeModule.
##
## Paying for an item (#480): after use_economy(economy, stock), request_item(key, ..., charge) takes
## `charge` ({type: amount}) from the stock when it queues the item (nothing is queued if the stock
## cannot pay all of it), a cancel refunds it as for request_entry() (floor(amount *
## cancel_refund_fraction), the returned refund is 0), and item_completed(key, paid) hands it over as
## `paid`: submit it with UpgradeModule.submit_paid(team, key, paid), which applies without charging
## again and gives `paid` back to the team's stock if the upgrade is refused (two producers finishing
## the same one). An item queued with no charge, or without use_economy(), completes with `paid` empty:
## submit it with UpgradeModule.submit(team, key), and the upgrade pays when its step applies it.

signal production_queued(scene: PackedScene, index: int)
signal production_started(scene: PackedScene)
signal production_progress(scene: PackedScene, progress: float)
## `exit` is the ground position to spawn the unit at (Vector2.INF: no free cell); `rally` is get_rally().
signal production_completed(scene: PackedScene, exit: Vector2, rally: Dictionary)
## `refund` is 0 unless the policy refunds.
signal production_cancelled(scene: PackedScene, refund: int)
## The item at the head waits for population capacity; `production_started` follows when it fits.
signal production_blocked(scene: PackedScene)
## The rally point was set or cleared; `rally` is get_rally().
signal rally_changed(rally: Dictionary)
## A request_item() item finished: do what `key` means. `paid` is what request_item() charged for it
## ({type: amount}; empty when it charged nothing): UpgradeModule.submit_paid(team, key, paid), or
## UpgradeModule.submit(team, key) when it is empty.
signal item_completed(key: StringName, paid: Dictionary)
## A request_item() item was cancelled; `refund` as for production_cancelled.
signal item_cancelled(key: StringName, refund: int)
## The queue was dropped without a per-item signal (use_population(), or the queue configured again): it is
## empty now, and what its items were charged went back to the stock (#414: the HUD queue reads it again).
signal queue_reset

## Rally kinds (get_rally()["kind"]).
const RALLY_NONE := &"none"
const RALLY_POINT := &"point"
const RALLY_ENTITY := &"entity"

## Most items the queue holds, the one in progress included.
@export var max_queue_size: int = 5
## Seconds an item takes when request() is given no duration.
@export var default_production_time: float = 5.0
## Fraction (0..1) of an item's cost reported as refund when cancelled. 0 = no refund.
@export_range(0.0, 1.0) var cancel_refund_fraction: float = 0.0
## Optional: E-06 events are emitted here (GameEvents.PRODUCTION_*), with this building's EntityId as
## the subject. Skipped while the building has no EntityId.
@export var channel: EventChannel
## The building's footprint on the ground plane, in world units, centred on the owner.
@export var footprint_size := Vector2(2.0, 2.0)
## Side of one exit cell (and of the square asked of the placement world for it), in world units.
@export_range(0.01, 100.0, 0.01, "or_greater") var exit_cell_size := 1.0
## Rings of cells around the footprint tried for the exit before giving up (Vector2.INF).
@export_range(1, 64, 1, "or_greater") var exit_search_rings := 3
## Initial rally point (#397): an offset from the building on the ground plane, (x, y) in 2D, (x, z) in 3D.
## From _ready it is a point rally at the building's position plus this offset, read when the rally is read,
## so a building placed after add_child() rallies next to where it stands; set_rally_point(),
## set_rally_target() or clear_rally() replace it. Vector2.ZERO is no rally. The editor's building gizmo
## drags it.
@export var rally_offset := Vector2.ZERO
## Which producer this is (e.g. &"barracks"): request_entry() only takes entries whose producer_kinds
## list it. Empty: any entry.
@export var producer_kind: StringName
## Advance on its own: in _physics_process, or from the followed driver's tick (follow_simulation). Turn it
## off to drive advance() yourself (tests, a fixed-tick world).
@export var auto_step := true

## The placement adapter asked for free exit cells: any object with `query(outline: PackedVector2Array)
## -> int` (0 free, 1 out of bounds, 2 blocked), e.g. the one ConstructionBridge.configure() takes. Null:
## every cell is free.
##
## Units that need different exits (a ground unit, an aircraft): give the object an optional
## `query_exit(outline: PackedVector2Array, scene: PackedScene) -> int` too. When it has one, the exit
## search asks it instead of query(), with the scene the exit is for: on completion the finished item's
## scene, from find_exit_position(scene) the scene passed (null without one). During the search on
## completion the finished item has already left the queue: get_scene(0) is the next item (null when it
## was the last), so do not read the queue to know what the exit is for.
var placement_world: Object

const MODEL_SCRIPT := "res://addons/cohors/dotnet/Production/ProductionModel.cs"

## The C# ProductionModel (C-18); the rules live there.
var _model: RefCounted = load(MODEL_SCRIPT).new()
var _scenes: Dictionary = {}
var _items: Dictionary = {}  # handle -> StringName key (request_item items)
var _durations: Dictionary = {}
var _entries: Dictionary = {}  # handle -> CatalogEntry (request_entry items)
var _charged: Dictionary = {}  # handle -> {economy, stock, cost} it was charged from (entries and items)
var _economy: RefCounted
var _stock := -1
var _next_handle: int = 1
var _driver: Node
var _step_seconds: float = 0.0
var _configured := false
var _producer := EntityId.INVALID # the owner's EntityId at configuration; the owner is gone by PREDELETE
var _population: RefCounted
var _team := 0
var _rally := {"kind": RALLY_NONE, "position": Vector2.INF, "target": EntityId.INVALID}
# True while the rally is the authored rally_offset: its position follows the building until replaced.
var _rally_from_offset := false


func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	_configure()  # exports are set by now; re-reads them, keeping nothing queued before _ready
	if rally_offset != Vector2.ZERO and rally_offset.is_finite():
		_set_rally(RALLY_POINT, Vector2.INF, EntityId.INVALID, true)


func _exit_tree() -> void:
	unfollow_simulation()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _model != null:
		# A destroyed building's held head item leaves with it: say so, or a listener (the HUD's
		# population highlight, #412) waits for an event that never comes.
		if _model.is_population_blocked():
			_emit_cancelled_on_delete()
		_model.clear()  # a destroyed building gives back the population its item in progress held


## Items reserve their population from `population` (a PopulationModule) for `team`; null removes
## the limit. Drops anything queued (and what it held; costs charged by request_entry() go back to their
## stock in full); call it before queueing.
func use_population(population: RefCounted, team: int) -> void:
	_population = population
	_team = team
	_ensure_configured()
	_scenes.clear()
	_items.clear()
	_model.use_population(_population, _team)
	_entries.clear()
	_return_charges()
	queue_reset.emit()


## request_entry() charges entry costs, and request_item() its `charge`, from `stock` of `economy` (an
## EconomyModule), and cancels refund there; null stops charging. Items already queued keep how they were charged.
func use_economy(economy: RefCounted, stock: int) -> void:
	_economy = economy
	_stock = stock


## True while the head item waits for population capacity.
func is_population_blocked() -> bool:
	return _model.is_population_blocked()


## Queues `scene`. Returns false (with a warning) when the queue is full or the item is invalid.
## `duration` < 0 uses default_production_time. `population` is what the produced unit will cost in
## its team's population; it is checked when the item would start, not here.
func request(scene: PackedScene, duration: float = -1.0, cost: int = 0, population: int = 0) -> bool:
	if scene == null:
		push_warning("ProductionComponent: cannot queue a null scene.")
		return false
	_ensure_configured()
	var handle := _next_handle
	_next_handle += 1  # reserved before enqueue: a production_queued listener may queue again
	var seconds := default_production_time if duration < 0.0 else duration
	_scenes[handle] = scene
	if not _model.enqueue_with_population(handle, scene.resource_path, seconds, cost, population):
		_scenes.erase(handle)
		return false
	return true


## Queues an item that is not a scene, named by `key` (a research, an upgrade...): the same queue, time,
## population and cancel as request(), and `cost` is only reported for the refund, as there. Completion
## fires item_completed(key, paid) instead of production_completed. With use_economy() a non-empty
## `charge` ({type: int amount}) is taken from the stock first, refunded on cancel as for request_entry(),
## and reported as `paid`; without use_economy() it is not charged and `paid` is empty. Returns false
## (with a warning for a bad key or charge), charging nothing, for an empty key, a charge with a
## negative or non-int amount, a full queue, or a stock that cannot pay.
func request_item(key: StringName, duration: float = -1.0, cost: int = 0, population: int = 0, charge: Dictionary = {}) -> bool:
	if key.is_empty():
		push_warning("ProductionComponent: cannot queue an item with an empty key.")
		return false
	if charge.values().any(func(amount: Variant) -> bool: return typeof(amount) != TYPE_INT or amount < 0):
		push_warning("ProductionComponent: the charge of '%s' needs int amounts >= 0." % key)
		return false
	_ensure_configured()  # before anything is recorded: configuring drops the queue and its records
	if _economy != null and not charge.is_empty() and (is_full() or not can_pay(charge)):
		return false
	var handle := _next_handle
	_next_handle += 1  # reserved before enqueue: a production_queued listener may queue again
	var seconds := default_production_time if duration < 0.0 else duration
	_items[handle] = key
	if _economy != null and not charge.is_empty():
		_charged[handle] = _charge(charge)
	if not _model.enqueue_with_population(handle, String(key), seconds, cost, population):
		_items.erase(handle)
		if _charged.has(handle):
			_refund(_charged[handle], 1.0)
			_charged.erase(handle)
		return false
	return true


## Queues a CatalogEntry: its scene, `time`, total cost (for the refund) and `population`, through
## request(). With use_economy() it first charges `entry.cost` from the stock. Returns false, charging
## nothing, when the entry is null, has no scene or invalid numbers (negative or non-finite time,
## negative population or cost), this producer_kind may not make it, the queue is full, or the stock
## cannot pay; the charge is given back if the queue still rejects the item.
## It does not check the entry's `requires`: the component has no requirement context. Check them
## first, e.g. `requirement_module.check(entry.id, context)["passed"]` after Catalog.register_requirements().
func request_entry(entry: CatalogEntry) -> bool:
	if entry == null or entry.scene == null:
		push_warning("ProductionComponent: request_entry needs an entry with a scene.")
		return false
	if not producer_kind.is_empty() and not entry.is_made_by(producer_kind):
		push_warning("ProductionComponent: '%s' cannot make '%s'." % [producer_kind, entry.id])
		return false
	if not is_finite(entry.time) or entry.time < 0.0 or entry.population < 0 or entry.cost.values().any(func(amount: int) -> bool: return amount < 0):
		push_warning("ProductionComponent: '%s' has a negative or non-finite time, population or cost." % entry.id)
		return false
	_ensure_configured()  # before anything is recorded: configuring drops the queue and its records
	if is_full() or not can_afford(entry):
		return false
	var charge := _charge(entry.cost)
	var handle := _next_handle  # request() takes this handle; it reserves it before production_queued fires
	_entries[handle] = entry  # before request(), so production_queued listeners can read get_entry()
	if _economy != null:
		_charged[handle] = charge
	if not request(entry.scene, entry.time, entry.total_cost(), entry.population):
		_entries.erase(handle)
		_charged.erase(handle)
		_refund(charge, 1.0)
		return false
	return true


## True when the economy stock holds every amount of `entry.cost` (always true without use_economy()).
func can_afford(entry: CatalogEntry) -> bool:
	return entry == null or can_pay(entry.cost)


## True when the economy stock holds every amount of `cost` ({type: amount}; always true without
## use_economy()).
func can_pay(cost: Dictionary) -> bool:
	if _economy == null:
		return true
	for type: String in cost:
		if _economy.stock_amount(_stock, type) < cost[type]:
			return false
	return true


## Cancels the item at `index` (0 = in progress). Returns the refund (0 by default), -1 if no such item.
## An item charged by request_entry() or request_item() is refunded into its stock here, so its
## returned (and emitted) refund is 0: do not pay it out again.
func cancel(index: int = 0) -> int:
	var scene := get_scene(index)
	var handle: int = _model.get_handle(index)
	# Read before cancelling: the cancel starts the next item, and a production_started listener may reset the queue.
	var is_item := _items.has(handle)
	var key: StringName = _items.get(handle, &"")
	var refund: int = _model.cancel(index)
	if refund >= 0:
		_emit_event(GameEvents.PRODUCTION_CANCELLED, handle, {"index": index})
		_scenes.erase(handle)
		_entries.erase(handle)
		if _charged.has(handle):
			_refund(_charged[handle], cancel_refund_fraction)
			_charged.erase(handle)
			refund = 0  # the component refunded the stock itself
		if is_item:
			_items.erase(handle)
			item_cancelled.emit(key, refund)
			return refund
		production_cancelled.emit(scene, refund)
	return refund


## One production step: advances the queue by `seconds`; returns what ProductionModel.advance returns. Runs
## in _physics_process (or on the followed driver's tick) while `auto_step` is on; turn `auto_step` off and
## call it from your own fixed tick instead.
func advance(seconds: float) -> int:
	return _model.advance(seconds)


## Completes the item in progress now (the developer console's `finish`, #403): advances the queue by the
## time the item still needs, through the same ProductionModel.advance as a tick, so PRODUCTION_COMPLETED
## and `production_completed` follow as usual and the next item starts from zero. Returns the items
## completed: 0 when the queue is empty or its head waits for population.
func finish() -> int:
	if _model.get_count() == 0:
		return 0
	return _model.advance(maxf(_model.get_remaining_seconds(), 0.000001))


## Advance from the simulation tick of `driver` (a SimulationDriver or SimulationFacade.driver) instead of
## _physics_process, while `auto_step` is on.
func follow_simulation(driver: Node) -> void:
	unfollow_simulation()
	if driver == null:
		return
	_driver = driver
	_step_seconds = float(driver.get_step_seconds())
	driver.connect(&"stepped", _on_simulation_stepped)


## Back to advancing in _physics_process (while `auto_step` is on).
func unfollow_simulation() -> void:
	if is_instance_valid(_driver) and _driver.is_connected(&"stepped", _on_simulation_stepped):
		_driver.disconnect(&"stepped", _on_simulation_stepped)
	_driver = null


func is_full() -> bool:
	return _model.is_full()


func is_empty() -> bool:
	return _model.is_empty()


func is_producing() -> bool:
	return _model.is_producing()


func get_count() -> int:
	return _model.get_count()


## Progress of the item in progress, 0..1.
func get_progress() -> float:
	return _model.get_progress()


## The scene queued at `index` (0 = in progress), or null.
func get_scene(index: int) -> PackedScene:
	return _scenes.get(_model.get_handle(index)) as PackedScene


## The key of the request_item() item at `index` (0 = in progress), or &"" (no such item, or a scene).
func get_item(index: int) -> StringName:
	return _items.get(_model.get_handle(index), &"")


## The CatalogEntry queued at `index` (0 = in progress), or null (no such item, or queued with request()).
func get_entry(index: int) -> CatalogEntry:
	return _entries.get(_model.get_handle(index)) as CatalogEntry


## What the item at `index` (0 = in progress) was charged from the economy stock ({type: amount}, a copy):
## the entry's cost for request_entry(), the `charge` for request_item(). Empty for an item charged nothing
## (no use_economy(), a request() item, or no such item). A cancel refunds floor(amount *
## cancel_refund_fraction) of each type of it to the stock (#414: the HUD's cancel tooltip reads it).
func get_charge(index: int) -> Dictionary:
	var charged: Dictionary = _charged.get(_model.get_handle(index), {})
	return (charged["cost"] as Dictionary).duplicate() if not charged.is_empty() else {}


## The rally point: {"kind": RALLY_NONE / RALLY_POINT / RALLY_ENTITY, "position": Vector2 (the point, or
## where the entity was when set; Vector2.INF for none), "target": the entity's EntityId (INVALID
## unless RALLY_ENTITY)}. A copy.
func get_rally() -> Dictionary:
	return _live_rally()


func has_rally() -> bool:
	return _rally["kind"] != RALLY_NONE


## Rallies produced units to a ground position.
func set_rally_point(position: Vector2) -> void:
	if not position.is_finite():
		push_warning("ProductionComponent: the rally point must be finite.")
		return
	_set_rally(RALLY_POINT, position, EntityId.INVALID)


## Rallies produced units to an entity (follow, harvest, garrison: the listener decides). `position` is
## where the target stands now; it orders the exit cells and places the marker.
func set_rally_target(target: int, position: Vector2) -> void:
	if not EntityId.is_valid(target):
		push_warning("ProductionComponent: the rally target must be a valid EntityId.")
		return
	_set_rally(RALLY_ENTITY, position if position.is_finite() else Vector2.INF, target)


func clear_rally() -> void:
	_set_rally(RALLY_NONE, Vector2.INF, EntityId.INVALID)


## Sets the rally from a CommandManager command (the `command` action on a selected producer): "move" to
## a position sets a point, "follow" / "attack" on an entity sets an entity target, "stop" clears it.
## `target` is what CommandManager passes: a Vector2/Vector3 for move, the target node for the others
## (`context.target_id` is its EntityId). Returns false for anything else.
func apply_command(command: String, target: Variant, context: Dictionary = {}) -> bool:
	match command:
		"move":
			if target is Vector2 or target is Vector3:
				set_rally_point(_to_plane(target))
				return true
		"follow", "attack":
			var id: int = context.get("target_id", EntityId.INVALID)
			if EntityId.is_valid(id):
				set_rally_target(id, _ground_of(target as Node) if target is Node else Vector2.INF)
				return true
		"stop":
			clear_rally()
			return true
	return false


## The owner's ground position: (x, y) in 2D, (x, z) in 3D; Vector2.ZERO for a node with no position.
func get_ground_position() -> Vector2:
	return _ground_of(owner if owner != null else get_parent())


## The first free exit cell around the footprint (see the class doc), or Vector2.INF. `scene` is what the
## exit is for: passed to placement_world.query_exit() when the world has it (see placement_world).
func find_exit_position(scene: PackedScene = null) -> Vector2:
	var center := get_ground_position()
	var cell := maxf(exit_cell_size, 0.0001)
	var rally_position: Vector2 = _live_rally()["position"]
	var toward: Vector2 = rally_position if rally_position != Vector2.INF else exit_front(center, footprint_size, cell, exit_search_rings)
	var half := Vector2(cell, cell) * 0.5
	var for_scene := placement_world != null and placement_world.has_method(&"query_exit")
	for ring in range(1, exit_search_rings + 1):
		for c in exit_candidates(center, footprint_size, ring, cell, toward):
			if placement_world == null:
				return c
			var outline := PackedVector2Array([
					c - half, Vector2(c.x + half.x, c.y - half.y), c + half, Vector2(c.x - half.x, c.y + half.y)])
			var result: int = int(placement_world.call(&"query_exit", outline, scene)) if for_scene \
					else int(placement_world.call(&"query", outline))
			if result == 0:
				return c
	return Vector2.INF


## The point exits are ordered toward when there is no rally: straight in front (+Y) of `center`, past the
## last of `rings` rings, so the +Y side's middle comes first. Kept near: Vector2 is 32-bit, a far point
## would round the distances into false ties. Static and pure, like exit_candidates().
static func exit_front(center: Vector2, footprint: Vector2, cell: float, rings: int) -> Vector2:
	return center + Vector2(0.0, 2.0 * (absf(footprint.y) + 2.0 * cell * rings))


## The cells of ring `ring` around a `footprint` centred on `center`, in the order find_exit_position()
## tries them: nearest `toward` first, ties in ring order. Static and pure, so the editor's building gizmo
## (#397) draws the same exit cell the runtime picks when nothing blocks it.
static func exit_candidates(center: Vector2, footprint: Vector2, ring: int, cell: float, toward: Vector2) -> PackedVector2Array:
	var candidates := _ring_cells(center, footprint, ring, cell)
	var order: Array[int] = []
	for i in candidates.size():
		order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool:
		var da := candidates[a].distance_squared_to(toward)
		var db := candidates[b].distance_squared_to(toward)
		return da < db or (da == db and a < b))
	var sorted := PackedVector2Array()
	for i in order:
		sorted.append(candidates[i])
	return sorted


## A route for RouteMarkers.set_rally(): from the building to the rally position. Empty without a rally
## position.
func rally_route() -> Dictionary:
	var rally_position: Vector2 = _live_rally()["position"]
	if rally_position == Vector2.INF:
		return {}
	return {"id": BaseComponent.entity_id_of(owner), "start": get_ground_position(), "waypoints": PackedVector2Array([rally_position])}


func _physics_process(delta: float) -> void:
	if auto_step and _driver == null and not Engine.is_editor_hint():
		_model.advance(delta)


func _on_simulation_stepped(_tick: int, steps_run: int, _dropped: int) -> void:
	if not auto_step:
		return
	for i in steps_run:
		_model.advance(_step_seconds)


func _ensure_configured() -> void:
	if not _configured:
		_configure()


func _configure() -> void:
	var producer := BaseComponent.entity_id_of(owner)
	_producer = producer
	_configured = true
	if _model != null:
		_model.clear()  # releases the population the replaced queue held
	_model = load(MODEL_SCRIPT).new()
	_entries.clear()
	_items.clear()
	_return_charges()
	_model.configure(producer, max_queue_size, cancel_refund_fraction)
	if _population != null:
		_model.use_population(_population, _team)
	queue_reset.emit()
	_model.connect(&"queued", _on_queued)
	_model.connect(&"started", _on_started)
	_model.connect(&"progress", _on_progress)
	_model.connect(&"completed", _on_completed)
	_model.connect(&"blocked", _on_blocked)


func _on_queued(handle: int, index: int) -> void:
	production_queued.emit(_scenes.get(handle), index)
	_emit_event(GameEvents.PRODUCTION_QUEUED, handle, {"index": index})


func _on_started(handle: int) -> void:
	production_started.emit(_scenes.get(handle))
	_emit_event(GameEvents.PRODUCTION_STARTED, handle, {})


func _on_progress(handle: int, progress: float) -> void:
	production_progress.emit(_scenes.get(handle), progress)
	_emit_event(GameEvents.PRODUCTION_PROGRESS, handle, {"progress": progress})


func _on_completed(handle: int) -> void:
	if _items.has(handle):
		var key: StringName = _items[handle]
		_emit_event(GameEvents.PRODUCTION_COMPLETED, handle, {"scene": null, "item": key})
		_items.erase(handle)
		var paid: Dictionary = _charged[handle]["cost"] if _charged.has(handle) else {}
		_charged.erase(handle)
		item_completed.emit(key, paid)
		return
	var scene := _scenes.get(handle) as PackedScene
	var exit := find_exit_position(scene)
	_emit_event(GameEvents.PRODUCTION_COMPLETED, handle, {"scene": scene, "exit_position": exit, "rally": get_rally()})
	_scenes.erase(handle)
	_entries.erase(handle)
	_charged.erase(handle)
	production_completed.emit(scene, exit, get_rally())


func _on_blocked(handle: int) -> void:
	production_blocked.emit(_scenes.get(handle))
	_emit_event(GameEvents.PRODUCTION_BLOCKED, handle, {})


## PRODUCTION_CANCELLED for the held head item while the component is freed. The owner was already
## detached by then, so the producer is the EntityId cached at configuration.
func _emit_cancelled_on_delete() -> void:
	if channel == null or not EntityId.is_valid(_producer):
		return
	var handle: int = _model.get_handle(0)
	var scene: PackedScene = _scenes.get(handle)
	channel.emit(GameEvent.create(GameEvents.PRODUCTION_CANCELLED, _producer, EntityId.INVALID, null,
		{"index": 0, "kind": scene.resource_path if scene != null else String(_items.get(handle, &""))}))


func _emit_event(event_name: StringName, handle: int, data: Dictionary) -> void:
	if channel == null or not EntityId.is_valid(BaseComponent.entity_id_of(owner)):
		return
	var scene: PackedScene = _scenes.get(handle)
	data["kind"] = scene.resource_path if scene != null else String(_items.get(handle, &""))
	channel.emit(GameEvent.create(event_name, owner.entity_id, EntityId.INVALID, null, data))


## Takes `cost` ({type: amount}) from the economy stock (nothing without use_economy()); returns the
## charge record a refund gives back.
func _charge(cost: Dictionary) -> Dictionary:
	if _economy != null:
		for type: String in cost:
			_economy.withdraw(_stock, type, cost[type])
	return {"economy": _economy, "stock": _stock, "cost": cost.duplicate()}


## The queue was dropped: every charged item gets its whole cost back.
func _return_charges() -> void:
	for handle: int in _charged:
		_refund(_charged[handle], 1.0)
	_charged.clear()


## Gives floor(amount * fraction) of each type of a charge back to the stock it was charged from. What
## a full (capacity-bound) stock does not accept is lost, as for any deposit, and named in a warning.
func _refund(charge: Dictionary, fraction: float) -> void:
	var economy: RefCounted = charge["economy"]
	if economy == null:
		return
	var cost: Dictionary = charge["cost"]
	for type: String in cost:
		var amount := floori(cost[type] * fraction)
		if amount > 0:
			var accepted: int = economy.deposit(charge["stock"], type, amount)
			if accepted < amount:
				push_warning("ProductionComponent: the stock is full; %d %s of the refund was lost." % [amount - accepted, type])


func _set_rally(kind: StringName, position: Vector2, target: int, from_offset := false) -> void:
	_rally = {"kind": kind, "position": position, "target": target}
	_rally_from_offset = from_offset
	rally_changed.emit(get_rally())


# The rally as get_rally() returns it: the authored rally_offset resolved against where the building is now.
func _live_rally() -> Dictionary:
	var rally := _rally.duplicate()
	if _rally_from_offset:
		rally["position"] = get_ground_position() + rally_offset
	return rally


## Cells of ring `ring` around the footprint centred on `center`: the perimeter of the rectangle whose
## half extents grow by (ring - 0.5) cells, sampled at most one cell apart. +Y side first, then -Y, then
## the -X and +X sides without their corners.
static func _ring_cells(center: Vector2, footprint: Vector2, ring: int, cell: float) -> PackedVector2Array:
	var extent := footprint.abs() * 0.5 + Vector2(cell, cell) * (float(ring) - 0.5)
	var nx := maxi(1, ceili(2.0 * extent.x / cell - 0.0001))
	var ny := maxi(1, ceili(2.0 * extent.y / cell - 0.0001))
	var cells := PackedVector2Array()
	for side in [1.0, -1.0]:
		for i in nx + 1:
			cells.append(center + Vector2(-extent.x + 2.0 * extent.x * i / nx, side * extent.y))
	for side in [-1.0, 1.0]:
		for i in range(1, ny):
			cells.append(center + Vector2(side * extent.x, -extent.y + 2.0 * extent.y * i / ny))
	return cells


static func _to_plane(world_position: Variant) -> Vector2:
	return Vector2(world_position.x, world_position.z) if world_position is Vector3 else world_position


static func _ground_of(node: Node) -> Vector2:
	if node is Node3D:
		var p := (node as Node3D).global_position if node.is_inside_tree() else (node as Node3D).position
		return Vector2(p.x, p.z)
	if node is Node2D:
		return (node as Node2D).global_position if node.is_inside_tree() else (node as Node2D).position
	return Vector2.ZERO
