class_name ReferenceScenario
extends RefCounted
## Base of the reference workload scenarios (M0.5-01, C-20). Subclasses name the map scene, the unit
## scene, the dimension, and the workload kind; the map scene's script builds the map and spawns and
## commands units. Units are spawned on the first tick after the navigation map has synchronized, so
## no navigation query runs against an empty map; the harness warm-up absorbs the spawn frame.
##
## Options (configure): unit_count (default 100), run_index (default 0, recorded only).

const NAVIGATION_TIMEOUT_TICKS := 600

var unit_count := 100
var run_index := 0

var _manifest := {}
var _map: Node
var _units: Array[Node] = []
var _legs: PackedInt32Array = []
var _points: Array[Vector2] = []
var _waiting_ticks := 0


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
	_map = load(get_map_scene()).instantiate()
	root.add_child(_map)
	_map.build(_manifest)
	return ""


func tick() -> String:
	if _units.is_empty():
		if not _map.is_navigation_ready():
			_waiting_ticks += 1
			if _waiting_ticks > NAVIGATION_TIMEOUT_TICKS:
				return "the navigation map did not synchronize within %d ticks" % NAVIGATION_TIMEOUT_TICKS
			return ""
		_spawn_all()
	return ""


func get_system_timings() -> Dictionary:
	return {}


func teardown() -> void:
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
