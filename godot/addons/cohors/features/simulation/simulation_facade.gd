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


## Creates one unit per position; returns their packed EntityIds in the same order.
func create_units(positions: PackedVector2Array) -> PackedInt64Array:
	return driver.create_units(positions)


## One move order per id; ids and targets must have the same size.
func submit_moves(ids: PackedInt64Array, targets: PackedVector2Array) -> bool:
	return driver.submit_moves(ids, targets)


func submit_stops(ids: PackedInt64Array) -> void:
	driver.submit_stops(ids)


## Runs one fixed step now (tests and tools); in a scene the driver steps itself from frame time.
func step_once() -> void:
	driver.step_once()


## A SimulationSnapshot: get_tick, get_count, get_ids, get_positions, get_velocities. The driver
## returns plain packed data and the handle is built here in GDScript (no managed RefCounted per call, #207).
func get_snapshot() -> SimulationSnapshot:
	return SimulationSnapshot.from_data(driver.get_snapshot())


func get_tick() -> int:
	return driver.get_tick()


## Steps dropped by the catch-up cap since start; non-zero means the simulation fell behind real time.
func get_total_dropped_steps() -> int:
	return driver.get_total_dropped_steps()


## Many orders in one call (M4-06, compressed rows): order k sends targets[k] to the recipients
## ids[offsets[k]..offsets[k + 1]). A selection-wide order is one row with every selected ID; a
## per-slot formation order is one row per slot. Stale IDs are dropped per recipient by the world.
func submit_move_orders(ids: PackedInt64Array, offsets: PackedInt32Array, targets: PackedVector2Array) -> bool:
	return driver.submit_move_orders(ids, offsets, targets)


## One stop order per row; same row layout as submit_move_orders, without targets.
func submit_stop_orders(ids: PackedInt64Array, offsets: PackedInt32Array) -> bool:
	return driver.submit_stop_orders(ids, offsets)


## True when `id` is a live simulated unit (the read view commands validate against).
func contains(id: int) -> bool:
	return driver.contains(id)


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
