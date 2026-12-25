@icon("res://addons/cohors/icons/simulation.svg")
class_name SimulationFacade
extends Node
## GDScript facade over the C# SimulationDriver (C-12, M4-01). It owns one driver node, steps the
## world at a fixed 30 Hz (capped catch-up, see FixedStepAccumulator), and talks to it in packed
## arrays only: one call per batch, never per entity. 3D callers pass (x, z) as Vector2.
##
## Commands submitted now are applied by the next step, never mid-step.

const DRIVER_SCRIPT := "res://addons/cohors/dotnet/Simulation/Hosting/SimulationDriver.cs"

## The driver node (a SimulationDriver); created in _init.
var driver: Node


func _init() -> void:
	driver = load(DRIVER_SCRIPT).new()
	driver.name = "SimulationDriver"
	add_child(driver)


## Binds a MovementProfile as the steering configuration; call before create_units.
func prepare(profile: Resource) -> bool:
	return driver.prepare(profile)


## Creates one unit per position; returns their packed EntityIds in the same order. `domain` is a
## movement domain id (NavigationProfile.domain): &"air" units fly at the constant `altitude` above the
## plane, &"water" and ground units follow the surface (the grid elevation, 0 without one). See
## SimulationSnapshot.get_heights().
func create_units(positions: PackedVector2Array, domain: StringName = MovementDomain.GROUND,
		altitude: float = 0.0) -> PackedInt64Array:
	return driver.create_units(positions, domain, altitude)


## One move order per id; ids and targets must have the same size.
func submit_moves(ids: PackedInt64Array, targets: PackedVector2Array) -> bool:
	return driver.submit_moves(ids, targets)


func submit_stops(ids: PackedInt64Array) -> void:
	driver.submit_stops(ids)


## Runs one fixed step now (tests and tools); in a scene the driver steps itself from frame time.
func step_once() -> void:
	driver.step_once()


## A SimulationSnapshot: get_tick, get_count, get_ids, get_positions, get_velocities, get_heights. The driver
## returns plain packed data and the handle is built here in GDScript (no managed RefCounted per call, #207).
func get_snapshot() -> SimulationSnapshot:
	return SimulationSnapshot.from_data(driver.get_snapshot())


func get_tick() -> int:
	return driver.get_tick()


## Steps dropped by the catch-up cap since start; non-zero means the simulation fell behind real time.
func get_total_dropped_steps() -> int:
	return driver.get_total_dropped_steps()


## Order policies of M8-02 (OrderPolicy in C#), one per row of submit_move_orders.
## REPLACE cancels the active and pending orders (the immediate order of M4-06, the default);
## APPEND joins the tail of the pending queue (active at once when the unit is idle; a full queue
## rejects it whole); INTERRUPT cancels the active order only and keeps the pending ones behind the new one.
enum OrderPolicy { REPLACE = 0, APPEND = 1, INTERRUPT = 2 }
## Values of `kind` in get_orders() and `commands` in drain_order_events() (SimCommandKind).
const ORDER_KIND_MOVE := 1
const ORDER_KIND_STOP := 2
const ORDER_KIND_WANDER := 3
## Attack-move (#340): moves like ORDER_KIND_MOVE; submit_engage_orders suspends it and submit_resume_orders
## continues it from where the unit stands.
const ORDER_KIND_ATTACK_MOVE := 4
## Hold position (#340): the unit stops and the order stays active until the next one (its target is unused).
const ORDER_KIND_HOLD := 5
## Values of `commands` in drain_order_events() for the engagement commands (#340); they are not orders.
const COMMAND_KIND_ENGAGE := 6
const COMMAND_KIND_RESUME := 7
## Values of `state` in get_orders() (OrderState).
const ORDER_STATE_QUEUED := 0
const ORDER_STATE_ACTIVE := 1
## Values of `kinds` in drain_order_events() (OrderEventKind).
const EVENT_QUEUED := 0
const EVENT_STARTED := 1
const EVENT_COMPLETED := 2
const EVENT_FAILED := 3
const EVENT_CANCELLED := 4
const EVENT_REJECTED := 5


## Many orders in one call (M4-06, compressed rows): order k sends targets[k] to the recipients
## ids[offsets[k]..offsets[k + 1]). A selection-wide order is one row with every selected ID; a
## per-slot formation order is one row per slot. Stale IDs are dropped per recipient by the world.
## `policies` holds one OrderPolicy per row (M8-02); empty means REPLACE for every row. `kinds` holds one
## ORDER_KIND_MOVE, ORDER_KIND_ATTACK_MOVE or ORDER_KIND_HOLD per row (#340; a hold's target is unused);
## empty means MOVE for every row.
func submit_move_orders(ids: PackedInt64Array, offsets: PackedInt32Array, targets: PackedVector2Array,
		policies: PackedInt32Array = PackedInt32Array(), kinds: PackedInt32Array = PackedInt32Array()) -> bool:
	return driver.submit_move_orders(ids, offsets, targets, policies, kinds)


## Engagements of attack-moving units (#340), rows as in submit_move_orders without policies: row k suspends
## the active ORDER_KIND_ATTACK_MOVE of its recipients and walks them to targets[k] (the enemy to chase, or
## the unit's own position to stand and fire). The order stays active; a recipient without an active
## attack-move is rejected (ORDER_FAILED, not_attack_moving). AttackMoveDriver issues these from target
## acquisition; they enter the command log, so a replay repeats them.
func submit_engage_orders(ids: PackedInt64Array, offsets: PackedInt32Array, targets: PackedVector2Array) -> bool:
	return driver.submit_engage_orders(ids, offsets, targets)


## Ends the engagements of the recipients (#340), rows as in submit_stop_orders: each attack-move route goes on
## from where the unit stands. A unit that is not engaged is left alone.
func submit_resume_orders(ids: PackedInt64Array, offsets: PackedInt32Array) -> bool:
	return driver.submit_resume_orders(ids, offsets)


## The unit's orders: the active one first, then the pending ones in execution order. Each entry has
## order_id, sequence, kind (ORDER_KIND_*), state (ORDER_STATE_*) and target. Empty for a stale ID.
func get_orders(id: int) -> Array[Dictionary]:
	var orders: Array[Dictionary] = []
	orders.assign(driver.get_orders(id))
	return orders


## Takes the order lifecycle events recorded since the last call, as parallel arrays (ticks, kinds,
## entities, order_ids, sequences, commands, reasons), in the order they happened. EVENT_* are the kinds.
func drain_order_events() -> Dictionary:
	return driver.drain_order_events()


## Drains the order lifecycle events into `channel` as E-03 events (ORDER_QUEUED, ORDER_STARTED,
## ORDER_COMPLETED, ORDER_EXECUTION_FAILED, ORDER_CANCELLED), each with payload order_id, sequence and tick, and
## reason where there is one. An accepted order that fails is ORDER_EXECUTION_FAILED; only a refused one (stale unit, full queue) is ORDER_FAILED, as at ingress.
## Returns the number emitted.
func emit_order_events(channel: EventChannel) -> int:
	var batch := drain_order_events()
	var kinds: PackedInt32Array = batch["kinds"]
	var names := [GameEvents.ORDER_QUEUED, GameEvents.ORDER_STARTED, GameEvents.ORDER_COMPLETED,
		GameEvents.ORDER_EXECUTION_FAILED, GameEvents.ORDER_CANCELLED, GameEvents.ORDER_FAILED]
	for i in kinds.size():
		var payload := {"order_id": batch["order_ids"][i], "sequence": batch["sequences"][i], "tick": batch["ticks"][i]}
		var reason: String = batch["reasons"][i]
		if kinds[i] in [EVENT_FAILED, EVENT_CANCELLED, EVENT_REJECTED]:
			payload["reason"] = reason
		if channel != null:
			channel.emit(GameEvent.create(names[kinds[i]], batch["entities"][i], EntityId.INVALID, null, payload))
	return kinds.size()


## One stop order per row; same row layout as submit_move_orders, without targets. A stop cancels the
## unit's active order and every pending one.
func submit_stop_orders(ids: PackedInt64Array, offsets: PackedInt32Array) -> bool:
	return driver.submit_stop_orders(ids, offsets)


## True when `id` is a live simulated unit (the read view commands validate against).
func contains(id: int) -> bool:
	return driver.contains(id)


## The unit's owner (a team id, Ownership.NEUTRAL), or null for an unknown or stale ID. Units start in team 0.
func get_team(id: int) -> Variant:
	var team: int = driver.get_team(id)
	return team if team >= Ownership.NEUTRAL else null


## Writes the unit's owner. Call it through OwnershipService (pass this facade as its `simulation`), which
## validates the change, orders it and announces it; false for a stale ID or an invalid owner.
func set_team(id: int, team: int) -> bool:
	return driver.set_team(id, team)


## The unit's simulation-plane position (x, z in 3D), or Vector2.INF for an unknown or stale ID.
func get_position(id: int) -> Vector2:
	return driver.get_position(id)


## Live unit IDs inside `rect` (simulation plane), from the spatial index; never a scan of Nodes.
func query_rect(rect: Rect2) -> PackedInt64Array:
	return driver.query_rect(rect)


## Live unit IDs within `radius` of `center`, nearest first, at most `max_results`.
func query_circle(center: Vector2, radius: float, max_results: int = 1) -> PackedInt64Array:
	return driver.query_circle(center, radius, max_results)


## True when the last query found more units than the world's query cap and returned the nearest.
func was_last_query_truncated() -> bool:
	return driver.get_last_query_truncated()


## Recipients the world refused so far (stale or unknown IDs, bad orders).
func get_rejected_commands() -> int:
	return driver.get_rejected_commands()


## The IDs among `ids` that are live simulated units, in order; one call for a whole group.
func filter_live(ids: PackedInt64Array) -> PackedInt64Array:
	return driver.filter_live(ids)


## Positions of `ids` in order (Vector2.INF for a stale or unknown ID); one call for a whole group.
func get_positions(ids: PackedInt64Array) -> PackedVector2Array:
	return driver.get_positions(ids)


## Gives the world a grid for path queries (M4-09): one byte per cell, row by row, non-zero is a wall.
## Call after prepare() and before create_units().
func prepare_navigation(width_cells: int, height_cells: int, cell_size: float, blocked: PackedByteArray) -> bool:
	return driver.prepare_navigation(width_cells, height_cells, cell_size, blocked)


## The last step's time in milliseconds per stage, in pipeline order (SimulationWorld stages).
func get_stage_milliseconds() -> PackedFloat64Array:
	return driver.get_stage_milliseconds()


## Interpolation alpha (0..1) of the fixed-step accumulator, for presentation.
func get_alpha() -> float:
	return driver.get_alpha()


func get_unit_count() -> int:
	return driver.get_unit_count()


## "native", "mixed" or "managed": where the world runs steering and path queries.
func get_kernel_backend() -> String:
	var steering: bool = driver.get_native_steering()
	var paths: bool = driver.get_native_paths()
	return "native" if steering and paths else "mixed" if steering or paths else "managed"
