extends RefCounted
## Whole-tick simulation benchmark (M4-08): the C# SimulationWorld at 1,000, 2,000, 5,000, and 10,000 units (M7-05), plus
## the snapshot write, with no rendering. One scenario tick is one 30 Hz world tick. Systems are the
## pipeline stages (commands, navigation_intent, steering, movement, post_step), the snapshot write, and
## the total, per unit count, in usec (`<stage>_nNNNNN`). The workload is SimulationTickBenchmark.cs:
## a walled 256 x 128 grid with one gap and a rotating 1/60 of the units re-ordered every tick. Local only.
## The world uses the C++ steering and A* kernels when the extension is loaded; COHORS_TICK_BACKEND=managed
## forces the C# code (the "before" figure of the M4-08 follow-up).

const BENCHMARK := "res://addons/cohors/dotnet/Simulation/SimulationTickBenchmark.cs"
const UNIT_COUNTS: Array[int] = [1000, 2000, 5000, 10000]
const STAGES: Array[String] = ["commands", "navigation_intent", "steering", "movement", "post_step"]

var _worlds := {}
var _timings := {}
var _manifest := {}


func get_id() -> String:
	return "simulation_tick"


func get_dimension() -> String:
	return "none"


func get_unit_count() -> int:
	return UNIT_COUNTS[-1]


func setup(_root: Node, _seed: int) -> String:
	for count in UNIT_COUNTS:
		var world: RefCounted = load(BENCHMARK).new()
		world.use_native = OS.get_environment("COHORS_TICK_BACKEND") != "managed"
		if world.populate(count) != count:
			return "simulation world rejected the %d-unit workload" % count
		_worlds[count] = world
	return ""


func tick() -> String:
	_timings = {}
	for count in UNIT_COUNTS:
		var world: RefCounted = _worlds[count]
		world.step()
		for i in STAGES.size():
			_timings["%s_n%05d" % [STAGES[i], count]] = world.ticks_to_usec(world.stage_ticks(i))
		_timings["snapshot_n%05d" % count] = world.ticks_to_usec(world.last_snapshot_ticks)
		_timings["total_n%05d" % count] = world.ticks_to_usec(world.last_total_ticks)
	return ""


func get_system_timings() -> Dictionary:
	return _timings


func get_manifest() -> Dictionary:
	if _manifest.is_empty():
		_manifest = _build_manifest()
	return _manifest


func _build_manifest() -> Dictionary:
	var stats := {}
	for count: int in _worlds:
		stats["n%05d" % count] = _worlds[count].get_stats()
	var backends := {}
	for count: int in _worlds:
		backends["n%05d" % count] = _worlds[count].backend
	return {"unit_counts": UNIT_COUNTS, "stats": stats, "backend": backends,
		"note": "simulation only (grid A* navigation, steering, snapshot write); backend per count says native or managed; no presentation"}


func teardown() -> void:
	_manifest = _build_manifest()
	_worlds.clear()
