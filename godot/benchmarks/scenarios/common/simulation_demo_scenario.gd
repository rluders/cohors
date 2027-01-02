class_name SimulationDemoScenario
extends RefCounted
## Base of the 5,000-unit demo scenarios (M4-09, C-20): `simulation_demo_2d` and `simulation_demo_3d` run a
## SimulationDemoWorld (demo/simulation/simulation_demo_world.gd) and differ only in the dimension.
##
## One scenario tick is one fixed 30 Hz world step: the simulation step, the snapshot write, then one
## presentation update, each timed on its own. The harness's tick samples are the simulation step plus the
## snapshot write (drain_tick_samples), so tick p95 compares with the tick budget and never includes
## rendering; the presentation update is a separate system, and the frame time (the interval between engine
## frames) is the only series that includes drawing. Systems, in usec per tick: the five simulation stages
## (`stage_<name>`), `sim_step`, `snapshot_copy`, `presentation_update`.
##
## Options (configure): unit_count (default 5,000; 1..60,480), run_index (recorded only). Headless runs use
## the dummy renderer: presentation_update is then the CPU side only, and the frame time excludes drawing.
## The route is part of the result: the manifest records every leg and the units that arrived.

var unit_count := 5000
var run_index := 0

var _world: SimulationDemoWorld
var _timings := {}
var _setup_usec := 0
var _load_ms := -1.0
var _last := {}


## Overridden by subclasses.
func get_id() -> String:
	return ""


func get_dimension() -> String:
	return ""


func get_unit_count() -> int:
	return unit_count


func configure(options: Dictionary) -> String:
	if options.has("unit_count"):
		var count := int(options["unit_count"])
		if count < 1 or count > SimulationDemoWorld.MAX_UNITS:
			return "unit_count %d is outside 1..%d" % [count, SimulationDemoWorld.MAX_UNITS]
		unit_count = count
	if options.has("run_index"):
		run_index = int(options["run_index"])
	if options.has("steering"):
		return "the simulation demo takes no --steering: it uses the native kernels when the extension is loaded"
	return ""


func setup(root: Node, seed: int) -> String:
	_setup_usec = Time.get_ticks_usec()
	_load_ms = -1.0
	_world = SimulationDemoWorld.new()
	_world.dimension = SpatialDimension.DIM_2D if get_dimension() == "2d" else SpatialDimension.DIM_3D
	_world.unit_count = unit_count
	_world.seed = seed
	_world.auto_step = false
	_world.scenery = DisplayServer.get_name() != "headless"
	root.add_child(_world)
	var error := _world.build()
	if not error.is_empty():
		return error
	if _world.scenery:
		_world.add_fixed_camera()
	_load_ms = (Time.get_ticks_usec() - _setup_usec) / 1000.0
	return ""


func tick() -> String:
	var error := _world.step()
	if not error.is_empty():
		return error
	_world.present(0.5)
	_timings = {
		"sim_step": _world.last_sim_usec,
		"snapshot_copy": _world.last_snapshot_usec,
		"presentation_update": _world.last_present_usec,
	}
	for i in SimulationDemoWorld.STAGE_NAMES.size():
		_timings["stage_" + SimulationDemoWorld.STAGE_NAMES[i]] = _world.last_stage_usec[i]
	return ""


func drain_tick_samples() -> Array:
	return _world.drain_tick_samples()


func get_system_timings() -> Dictionary:
	return _timings


func get_load_ms() -> float:
	return _load_ms


func get_manifest() -> Dictionary:
	var manifest: Dictionary = _world.describe() if _world != null and is_instance_valid(_world) else _last.duplicate()
	manifest["scenario"] = get_id()
	manifest["run_index"] = run_index
	manifest["presentation"] = "multimesh"
	manifest["renderer"] = DisplayServer.get_name()
	manifest["headless"] = DisplayServer.get_name() == "headless"
	manifest["moved_units"] = _moved_share(manifest)
	return manifest


func teardown() -> void:
	if _world != null and is_instance_valid(_world):
		_last = _world.describe()
		_last["moved_units"] = _moved_share({})
		_world.queue_free()
	_world = null


## Share of units away from their spawn slot at the end of the run (a unit that came back counts as not moved), so a run that never moves anything cannot pass as a route.
func _moved_share(manifest: Dictionary) -> float:
	if _world == null or not is_instance_valid(_world):
		return float(manifest.get("moved_units", 0.0))
	var snapshot := _world.sim.get_snapshot()
	var positions: PackedVector2Array = snapshot.get_positions()
	var moved := 0
	for i in positions.size():
		if positions[i].distance_squared_to(_world.unit_slot(i, SimulationDemoWorld.LEFT_ORIGIN)) > 4.0:
			moved += 1
	return float(moved) / maxi(1, positions.size())
