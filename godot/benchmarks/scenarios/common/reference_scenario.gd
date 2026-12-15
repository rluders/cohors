class_name ReferenceScenario
extends RefCounted
## Base of the reference workload scenarios (M0.5-01, C-20). Subclasses name the map scene, the unit
## scene, the dimension, and the workload kind; the map scene's script builds the map and spawns and
## commands units. Units are spawned on the first tick after the navigation map has synchronized, so
## no navigation query runs against an empty map; the harness warm-up absorbs the spawn frame.
##
## Options (configure): unit_count (default 100), run_index (default 0, recorded only).
##
## Instrumentation (M0.5-02). The legacy simulation runs in engine physics steps, not in tick(), and
## the engine's time monitors only report a per-second maximum, so steps are timed explicitly:
##   step                  physics_frame signal → next physics_frame or process_frame (tick samples)
##   movement              first → last probe _physics_process: every unit's _physics_process,
##                         including the state machines
##   navigation_and_physics  last probe → end of step: navigation map sync, path queries, avoidance and
##                         its velocity_computed callbacks (rotation, move_and_slide), physics step
##   render_cpu / render_gpu  RenderingServer per-viewport render time (+ frame setup on the CPU);
##                         absent when headless
## Navigation and physics cannot be split without engine instrumentation; the report's
## monitors_max_ms.navigation_process bounds the navigation share.

## Spawning waits for the navigation map at most this long (wall time; frame rates vary widely).
const NAVIGATION_TIMEOUT_MSEC := 10000

var unit_count := 100
var run_index := 0

var _manifest := {}
var _map: Node
var _units: Array[Node] = []
var _legs: PackedInt32Array = []
var _points: Array[Vector2] = []
var _waiting_ticks := 0
var _setup_usec := 0
var _load_ms := -1.0
var _tree: SceneTree
var _probes: Array[Node] = []
var _step := {}
var _completed_steps: Array[Dictionary] = []
var _pending_ticks: Array = []
var _measure_render := false


## Overridden by subclasses.
func get_id() -> String:
	return ""


func get_dimension() -> String:
	return ""


func get_workload_kind() -> String:
	return ""


func get_map_scene() -> String:
	return ""


func get_unit_scene() -> String:
	return ""


func get_unit_count() -> int:
	return unit_count


## Applies runner options. Returns "" or the error.
func configure(options: Dictionary) -> String:
	if options.has("unit_count"):
		var count := int(options["unit_count"])
		if count < ReferenceWorkload.MIN_UNITS or count > ReferenceWorkload.MAX_UNITS:
			return "unit_count %d is outside %d..%d" % [count, ReferenceWorkload.MIN_UNITS, ReferenceWorkload.MAX_UNITS]
		unit_count = count
	if options.has("run_index"):
		run_index = int(options["run_index"])
	return ""


func get_manifest() -> Dictionary:
	return _manifest


func get_spawned_units() -> Array[Node]:
	return _units


func setup(root: Node, seed: int) -> String:
	_manifest = ReferenceWorkload.build_manifest(get_id(), get_dimension(), get_workload_kind(),
		get_map_scene(), get_unit_scene(), unit_count, seed, run_index)
	# The legacy unit code draws from the global generator in _ready; seed it so runs repeat.
	seed(seed)
	_units.clear()
	_legs.clear()
	_waiting_ticks = 0
	_setup_usec = Time.get_ticks_usec()
	_load_ms = -1.0
	_map = load(get_map_scene()).instantiate()
	root.add_child(_map)
	_map.build(_manifest)
	_install_instrumentation(root)
	return ""


func tick() -> String:
	if _units.is_empty():
		if not _map.is_navigation_ready():
			_waiting_ticks += 1
			if Time.get_ticks_usec() - _setup_usec > NAVIGATION_TIMEOUT_MSEC * 1000:
				return "the navigation map did not synchronize within %d ms" % NAVIGATION_TIMEOUT_MSEC
			return ""
		_spawn_all()
		_load_ms = (Time.get_ticks_usec() - _setup_usec) / 1000.0
	return ""


## Per-step movement and navigation_and_physics (usec arrays) for the steps completed since the last
## call, plus this frame's render times.
func get_system_timings() -> Dictionary:
	var timings := {"movement": [], "navigation_and_physics": []}
	for step in _completed_steps:
		_pending_ticks.append(step["end"] - step["start"])
		if step.has("movement_start") and step.has("movement_end"):
			timings["movement"].append(step["movement_end"] - step["movement_start"])
			timings["navigation_and_physics"].append(step["end"] - step["movement_end"])
	_completed_steps.clear()
	if _measure_render:
		var viewport := _tree.root.get_viewport_rid()
		timings["render_cpu"] = (RenderingServer.viewport_get_measured_render_time_cpu(viewport)
			+ RenderingServer.get_frame_setup_time_cpu()) * 1000.0
		timings["render_gpu"] = RenderingServer.viewport_get_measured_render_time_gpu(viewport) * 1000.0
	return timings


## Usec of every physics step since the last call.
func drain_tick_samples() -> Array:
	var ticks := _pending_ticks
	_pending_ticks = []
	return ticks


func get_load_ms() -> float:
	return _load_ms


func teardown() -> void:
	_remove_instrumentation()
	_units.clear()
	_legs.clear()
	_points.clear()
	_map = null


func _spawn_all() -> void:
	var unit_scene: PackedScene = load(get_unit_scene())
	_points = ReferenceWorkload.spawn_points(_manifest)
	_legs.resize(_points.size())
	for index in _points.size():
		var unit: Node = _map.spawn(unit_scene, _points[index])
		_units.append(unit)
		unit.movement_finished.connect(_on_movement_finished.bind(index), CONNECT_DEFERRED)


## Ping-pong: odd legs go to the mirrored point, even legs return to the spawn point.
func _on_movement_finished(index: int) -> void:
	if index >= _units.size() or not is_instance_valid(_units[index]):
		return
	_legs[index] += 1
	var spawn := _points[index]
	var target := ReferenceWorkload.mirror(spawn) if _legs[index] % 2 == 1 else spawn
	_map.command(_units[index], target)


func _install_instrumentation(root: Node) -> void:
	_tree = root.get_tree()
	_step = {}
	_completed_steps.clear()
	_pending_ticks = []
	var probe_script := preload("res://benchmarks/scenarios/common/physics_probe.gd")
	for entry: Array in [["ProbeFirst", -2147483648, _on_probe_first], ["ProbeLast", 2147483647, _on_probe_last]]:
		var probe: Node = probe_script.new()
		probe.name = entry[0]
		probe.process_physics_priority = entry[1]
		probe.on_physics = entry[2]
		root.add_child(probe)
		_probes.append(probe)
	_tree.physics_frame.connect(_on_physics_frame)
	_tree.process_frame.connect(_close_step)
	_measure_render = DisplayServer.get_name() != "headless"
	if _measure_render:
		RenderingServer.viewport_set_measure_render_time(_tree.root.get_viewport_rid(), true)


func _remove_instrumentation() -> void:
	if _tree != null:
		if _tree.physics_frame.is_connected(_on_physics_frame):
			_tree.physics_frame.disconnect(_on_physics_frame)
		if _tree.process_frame.is_connected(_close_step):
			_tree.process_frame.disconnect(_close_step)
		if _measure_render:
			RenderingServer.viewport_set_measure_render_time(_tree.root.get_viewport_rid(), false)
	for probe in _probes:
		if is_instance_valid(probe):
			probe.queue_free()
	_probes.clear()
	_step = {}
	_completed_steps.clear()
	_pending_ticks = []


func _on_physics_frame() -> void:
	_close_step()
	_step = {"start": Time.get_ticks_usec()}


func _on_probe_first() -> void:
	if not _step.is_empty():
		_step["movement_start"] = Time.get_ticks_usec()


func _on_probe_last() -> void:
	if not _step.is_empty():
		_step["movement_end"] = Time.get_ticks_usec()


func _close_step() -> void:
	if _step.is_empty():
		return
	_step["end"] = Time.get_ticks_usec()
	_completed_steps.append(_step)
	_step = {}
