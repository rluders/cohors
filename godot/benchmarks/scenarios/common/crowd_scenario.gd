class_name CrowdScenario
extends RefCounted
## Base of the choke-point crowd scenarios (M3-09, C-20): `crowd_2d` and `crowd_3d` run a CrowdWorld
## (demo/crowd/crowd_world.gd) and differ only in the dimension. tick() is one fixed 30 Hz world tick,
## so the harness's tick time is the whole crowd update: path queries, neighbour lists, steering,
## integration, the walkability clamp, and the per-unit apply. The MovementSystem phases are reported
## as systems (MovementSystem.STEP_PHASES, ms per tick).
##
## Options (configure): unit_count (default 1,000; 1..10,240: one map lane per 1,024, see
## CrowdWorld), run_index (recorded only), steering ("auto", "managed", or "native"; default auto, the
## comparison switch), variant ("unbound" or "bound"; default unbound): "bound" binds an AttributeBridge
## and gives every unit a x1.0 movement_speed modifier, so every unit takes the attribute read path (#357).
##
## The route is part of the result: a deadlocked leg or a failed unit fails the tick, and so the run.
## The manifest records every finished leg (ticks and units that finished) and `route_complete`, true
## when at least one full leg ran. Run enough frames for one leg; the recommended command is in
## docs/performance/crowd/README.md.

const VARIANTS: Array[String] = ["unbound", "bound"]

var unit_count := 1000
var run_index := 0
var steering := MovementProfile.STEERING_AUTO
var variant := "unbound"

var _world: CrowdWorld
var _timings := {}
var _setup_usec := 0
var _load_ms := -1.0
var _legs: Array[Dictionary] = []
var _last_world := {}


## Overridden by subclasses.
func get_id() -> String:
	return ""


func get_dimension() -> String:
	return ""


func get_unit_count() -> int:
	return unit_count


## Applies runner options. Returns "" or the error.
func configure(options: Dictionary) -> String:
	if options.has("unit_count"):
		var count := int(options["unit_count"])
		if count < 1 or count > CrowdWorld.MAX_UNITS:
			return "unit_count %d is outside 1..%d" % [count, CrowdWorld.MAX_UNITS]
		unit_count = count
	if options.has("run_index"):
		run_index = int(options["run_index"])
	if options.has("steering"):
		var index := CrowdWorld.STEERING_NAMES.find(String(options["steering"]))
		if index < 0:
			return "steering must be one of %s (is '%s')" % [CrowdWorld.STEERING_NAMES, options["steering"]]
		steering = index
	if options.has("variant"):
		var name := String(options["variant"])
		if not name in VARIANTS:
			return "variant must be one of %s (is '%s')" % [VARIANTS, name]
		variant = name
	return ""


func setup(root: Node, seed: int) -> String:
	if steering == MovementProfile.STEERING_NATIVE and not ClassDB.class_exists(&"CohorsSteering"):
		return "steering is native but the cohors_native extension is not loaded; build native/ first (docs/native/README.md)"
	_setup_usec = Time.get_ticks_usec()
	_load_ms = -1.0
	_legs.clear()
	_world = CrowdWorld.new()
	_world.dimension = SpatialDimension.DIM_2D if get_dimension() == "2d" else SpatialDimension.DIM_3D
	_world.unit_count = unit_count
	_world.seed = seed
	_world.steering_backend = steering
	_world.bound_attributes = variant == "bound"
	_world.auto_step = false
	var windowed := DisplayServer.get_name() != "headless"
	_world.visible_units = windowed
	_world.leg_completed.connect(_on_leg_completed)
	# The world builds itself in _ready, on the first frame: the harness calls setup() before the tree
	# has run one, and the units register with the EntityRegistry only once they are ready.
	root.add_child(_world)
	return ""


func tick() -> String:
	if _load_ms < 0.0:
		if not _world.is_built():
			return _world.get_error() if not _world.get_error().is_empty() else "the crowd world did not build"
		if not _world.get_error().is_empty():
			return _world.get_error()
		if DisplayServer.get_name() != "headless":
			_world.add_fixed_camera()
		_load_ms = (Time.get_ticks_usec() - _setup_usec) / 1000.0
	var error := _world.step()
	_timings = _world.movement.get_step_timings()
	return error


func get_system_timings() -> Dictionary:
	return _timings


func get_load_ms() -> float:
	return _load_ms


func get_manifest() -> Dictionary:
	var world := _last_world if _world == null else _describe_world()
	var lanes := CrowdWorld.lane_count(unit_count)
	return {
		"schema": "cohors.crowd_workload_manifest",
		"version": CrowdWorld.WORKLOAD_VERSION,
		"scenario": get_id(),
		"dimension": get_dimension(),
		"unit_count": unit_count,
		"run_index": run_index,
		"variant": variant,
		"steering_requested": CrowdWorld.STEERING_NAMES[steering],
		"steering": world.get("steering", "unknown"),
		"neighbor_index": world.get("neighbor_index", "unknown"),
		"tick_hz": 30,
		"map": {"cells": [CrowdWorld.WIDTH, CrowdWorld.map_height(lanes)], "cell_size": 1.0, "wall_x": CrowdWorld.WALL_X,
			"wall_thickness": CrowdWorld.WALL_THICKNESS, "gap_width": CrowdWorld.GAP_WIDTH, "lanes": lanes,
			"lane_cells": [CrowdWorld.WIDTH, CrowdWorld.HEIGHT], "divider": CrowdWorld.DIVIDER},
		"orders": {"layout": "grid", "slot_spacing": CrowdWorld.SLOT_SPACING, "per_lane": true,
			"ranks": CrowdWorld.spawn_rows(ceili(float(unit_count) / lanes)), "left_anchor": [CrowdWorld.LEFT_ANCHOR.x, CrowdWorld.LEFT_ANCHOR.y],
			"right_anchor": [CrowdWorld.RIGHT_ANCHOR.x, CrowdWorld.RIGHT_ANCHOR.y], "pattern": "ping_pong"},
		"leg_time_limit_s": CrowdWorld.LEG_TIME_LIMIT,
		"legs": _legs.duplicate(),
		"route_complete": not _legs.is_empty() and _legs.all(func(leg: Dictionary) -> bool: return leg.finished == unit_count),
		"current_leg": world.get("current_leg", {}),
		"movement_states": world.get("movement_states", {}),
		"ticks": world.get("ticks", 0),
		"error": world.get("error", ""),
	}


func teardown() -> void:
	if _world != null and is_instance_valid(_world):
		_last_world = _describe_world()
		_world.queue_free()
	_world = null


func _describe_world() -> Dictionary:
	var movement_states := PackedInt32Array([0, 0, 0]) # idle, pending path, moving
	for unit: Node in _world.units:
		movement_states[unit.mover.state] += 1
	return {
		"steering": _world.get_steering_implementation(),
		"neighbor_index": _world.get_neighbor_index_implementation(),
		"current_leg": _world.get_leg_result(),
		"movement_states": {"idle": movement_states[UnitMover.State.IDLE],
			"pending": movement_states[UnitMover.State.PENDING], "moving": movement_states[UnitMover.State.MOVING]},
		"ticks": _world.total_ticks,
		"error": _world.get_error(),
	}


func _on_leg_completed(result: Dictionary) -> void:
	_legs.append(result)
