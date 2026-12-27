@tool
class_name DebugDockModel
extends RefCounted
## Data behind the Cohors debug dock (M7-02): rolling frame and tick samples with p50/p95, the scale's
## budget, and one panel dictionary per inspected system. Read-only: it only calls getters on the
## nodes it finds and writes nothing but the debug overlays' own enable flags (set_overlays_enabled).
##
## A panel is {"id", "title", "has_data": bool, "message": String, "rows": Array of [label, value]}.
## A panel without data carries an explicit message saying what is missing.
##
## In the editor a node whose script is not a tool script (SimulationFacade, the C# SimulationDriver and
## GridNavigationBackend) is a placeholder: its methods do not exist. discover() reports such a source as
## null and lists it under "editor_only", and its panels say it runs only in the game (#476).

const PANEL_ORDER: Array[String] = ["grid", "flow", "vision", "movement", "ticks", "snapshot", "entities"]
const PANEL_TITLES := {
	"grid": "Grid and chunks",
	"flow": "Flow field and path",
	"vision": "Vision visibility",
	"movement": "Movement and steering",
	"ticks": "Simulation tick stages",
	"snapshot": "Snapshot sizes",
	"entities": "Entity counts",
}
const STAGE_NAMES: Array[String] = ["commands", "navigation_intent", "steering", "movement", "post_step"]
## Bytes per unit in a packed snapshot: id (8) + position (8) + velocity (8).
const SNAPSHOT_BYTES_PER_UNIT := 24
## Group a vision backend or overlay joins to appear in the dock (the M5 vision tasks own the nodes).
const VISION_GROUP := &"cohors_vision_debug"
const VISION_OVERLAY_GROUP := &"cohors_vision_overlay"

var frame_ms := RollingSamples.new()
var tick_ms := RollingSamples.new()
var _last_tick := -1


## A fixed-size ring of float samples with percentiles.
class RollingSamples extends RefCounted:
	var capacity := 240
	var _values := PackedFloat32Array()
	var _next := 0

	func add(value: float) -> void:
		if _values.size() < capacity:
			_values.append(value)
		else:
			_values[_next] = value
		_next = (_next + 1) % capacity

	func size() -> int:
		return _values.size()

	## Samples oldest to newest.
	func ordered() -> PackedFloat32Array:
		if _values.size() < capacity:
			return _values.duplicate()
		var result := _values.slice(_next)
		result.append_array(_values.slice(0, _next))
		return result

	## Nearest-rank percentile (fraction 0..1); 0.0 without samples.
	func percentile(fraction: float) -> float:
		if _values.is_empty():
			return 0.0
		var sorted := _values.duplicate()
		sorted.sort()
		return sorted[clampi(ceili(fraction * sorted.size()) - 1, 0, sorted.size() - 1)]

	func last() -> float:
		if _values.is_empty():
			return 0.0
		return _values[(_next - 1 + _values.size()) % _values.size()]


## The frame and tick p95 budgets in ms for a scale of `units` simulated entities (performance budgets:
## 1k, 2k, 5k, 10k rows).
static func budget_for(units: int) -> Dictionary:
	if units <= 1000:
		return {"scale": "1k", "frame_ms": 16.6, "tick_ms": 8.0}
	if units <= 2000:
		return {"scale": "2k", "frame_ms": 16.6, "tick_ms": 16.6}
	if units <= 5000:
		return {"scale": "5k", "frame_ms": 33.3, "tick_ms": 33.3}
	return {"scale": "10k", "frame_ms": 50.0, "tick_ms": 33.3}


## Records one frame; also one tick sample when `tick` is new (a driver that does not step adds none).
func record(frame_time_ms: float, tick: int = -1, tick_time_ms: float = 0.0) -> void:
	frame_ms.add(frame_time_ms)
	if tick >= 0 and tick != _last_tick:
		if _last_tick >= 0:
			tick_ms.add(tick_time_ms)
		_last_tick = tick


func clear() -> void:
	frame_ms = RollingSamples.new()
	tick_ms = RollingSamples.new()
	_last_tick = -1


## p50/p95, the last sample, and the budget comparison for one series ("frame" or "tick").
func stats(series: String, units: int) -> Dictionary:
	var samples := frame_ms if series == "frame" else tick_ms
	var budget: float = budget_for(units)["%s_ms" % series]
	var p95 := samples.percentile(0.95)
	return {
		"has_data": samples.size() > 0,
		"count": samples.size(),
		"p50": samples.percentile(0.5),
		"p95": p95,
		"last": samples.last(),
		"budget": budget,
		"within_budget": samples.size() > 0 and p95 <= budget,
	}


## The first node under `root` (including it) matching `predicate`, or null.
static func find_node(root: Node, predicate: Callable) -> Node:
	if root == null:
		return null
	if predicate.call(root):
		return root
	for child in root.get_children():
		var found := find_node(child, predicate)
		if found:
			return found
	return null


static func find_nodes(root: Node, predicate: Callable) -> Array[Node]:
	var result: Array[Node] = []
	if root == null:
		return result
	if predicate.call(root):
		result.append(root)
	for child in root.get_children():
		result.append_array(find_nodes(child, predicate))
	return result


## False for a placeholder: in the editor, a node whose script is not a tool script has no methods.
static func is_live(node: Object) -> bool:
	if node == null or not Engine.is_editor_hint():
		return true
	var script: Script = node.get_script()
	return script == null or script.is_tool()


## The nodes the panels read, found under `root`; a missing one is null. A placeholder (see is_live) is
## null too, and listed under "editor_only" by source key so the panels can say why it has no data.
static func discover(root: Node) -> Dictionary:
	var facade := find_node(root, func(n: Node) -> bool: return n is SimulationFacade)
	var sources := {
		"facade": facade,
		# A placeholder facade has no driver of its own: report the facade as the driver source.
		"driver": (facade.driver if is_live(facade) else facade) if facade
			else find_node(root, func(n: Node) -> bool: return n.has_method("get_stage_milliseconds")),
		"runtime": find_node(root, func(n: Node) -> bool: return n.has_method("has_grid") and n.has_method("get_chunk_revision")),
		"backend": find_node(root, func(n: Node) -> bool: return n.has_method("get_flow_cache_stats")),
		"movement": find_node(root, func(n: Node) -> bool: return n is MovementSystem),
		"registry": find_node(root, func(n: Node) -> bool: return n is EntityRegistry),
		"vision": find_node(root, func(n: Node) -> bool: return n.is_in_group(VISION_GROUP) and n.has_method("get_debug_stats")),
		"nav_overlays": find_nodes(root, func(n: Node) -> bool: return n is NavigationGridOverlay2D or n is NavigationGridOverlay3D),
		"vision_overlays": find_nodes(root, func(n: Node) -> bool: return n.is_in_group(VISION_OVERLAY_GROUP) and "enabled_at_runtime" in n),
	}
	var editor_only := {}
	for key in ["facade", "driver", "runtime", "backend", "movement", "registry", "vision"]:
		if not is_live(sources[key]):
			editor_only[key] = sources[key]
			sources[key] = null
	sources["editor_only"] = editor_only
	return sources


## `fallback`, or the "runs only in the game" message of the first of `keys` that discover() found as a
## placeholder.
static func _missing(sources: Dictionary, keys: Array, fallback: String) -> String:
	var editor_only: Dictionary = sources.get("editor_only", {})
	for key in keys:
		var node: Node = editor_only.get(key)
		if node:
			var script: Script = node.get_script()
			var type: String = script.get_global_name() if script else ""
			return "No data: %s runs only in the game." % (type if type else String(node.name))
	return fallback


## Number of simulated units, from the driver or the registry; 0 when neither is present.
static func unit_count(sources: Dictionary) -> int:
	var driver: Node = sources["driver"]
	if driver and driver.has_method("get_unit_count"):
		return driver.get_unit_count()
	var registry: Node = sources["registry"]
	return registry.live_count() if registry else 0


## Every panel, keyed by id. `sources` is discover()'s result.
func collect(sources: Dictionary) -> Dictionary:
	return {
		"grid": _grid_panel(sources),
		"flow": _flow_panel(sources),
		"vision": _vision_panel(sources),
		"movement": _movement_panel(sources),
		"ticks": _ticks_panel(sources),
		"snapshot": _snapshot_panel(sources),
		"entities": _entities_panel(sources),
	}


static func _panel(id: String, rows: Array, message: String) -> Dictionary:
	return {"id": id, "title": PANEL_TITLES[id], "has_data": message.is_empty(), "message": message, "rows": rows}


static func _grid_panel(sources: Dictionary) -> Dictionary:
	var runtime: Node = sources["runtime"]
	if runtime == null:
		return _panel("grid", [], _missing(sources, ["runtime"], "No data: no NavigationGridRuntime in the scene."))
	if not runtime.has_grid():
		return _panel("grid", [], "No data: the navigation runtime has no grid yet.")
	var grid: Resource = runtime.get("Grid")
	var rows: Array = [["Revision", runtime.get_revision()]]
	if grid:
		var size: Variant = grid.get("Size") if "Size" in grid else null
		if size is Vector2i:
			rows.append(["Cells", "%d x %d" % [size.x, size.y]])
	for overlay in sources["nav_overlays"]:
		if overlay.get("stats") is Dictionary:
			rows.append(["Overlay cells drawn", overlay.stats.get("drawn_cells", 0)])
			rows.append(["Overlay truncated", overlay.stats.get("truncated", false)])
			break
	return _panel("grid", rows, "")


static func _flow_panel(sources: Dictionary) -> Dictionary:
	var backend: Node = sources["backend"]
	if backend == null:
		return _panel("flow", [], _missing(sources, ["backend"], "No data: no grid navigation backend in the scene."))
	var cache: Dictionary = backend.get_flow_cache_stats()
	var rows: Array = [
		["Implementation", backend.get_implementation() if backend.has_method("get_implementation") else "unknown"],
		["Flow cache entries", "%d / %d" % [cache.get("entries", 0), cache.get("max_entries", 0)]],
		["Flow cache bytes", cache.get("bytes", 0)],
		["Hits / misses", "%d / %d" % [cache.get("hits", 0), cache.get("misses", 0)]],
		["Invalidations / evictions", "%d / %d" % [cache.get("invalidations", 0), cache.get("evictions", 0)]],
	]
	if backend.has_method("get_last_query"):
		var last: Dictionary = backend.get_last_query()
		if not last.is_empty():
			rows.append(["Last query", str(last)])
	return _panel("flow", rows, "")


static func _vision_panel(sources: Dictionary) -> Dictionary:
	var vision: Node = sources["vision"]
	if vision == null:
		return _panel("vision", [], _missing(sources, ["vision"],
			"No data: no vision backend reports debug stats (group %s)." % VISION_GROUP))
	var stats: Dictionary = vision.get_debug_stats()
	if stats.is_empty():
		return _panel("vision", [], "No data: the vision backend has no stats yet.")
	var rows: Array = []
	for key in stats:
		rows.append([str(key).capitalize().replace("_", " "), stats[key]])
	return _panel("vision", rows, "")


static func _movement_panel(sources: Dictionary) -> Dictionary:
	var movement: Node = sources["movement"]
	var driver: Node = sources["driver"]
	if movement == null and driver == null:
		return _panel("movement", [], _missing(sources, ["movement", "driver"],
			"No data: no MovementSystem or simulation driver in the scene."))
	var rows: Array = []
	if movement:
		rows.append(["Registered movers", movement.get_mover_count()])
		for phase in movement.get_step_timings():
			rows.append(["Mover phase %s (us)" % phase, movement.get_step_timings()[phase]])
	if driver:
		rows.append(["Simulated units", driver.get_unit_count()])
		rows.append(["Rejected commands", driver.get_rejected_commands()])
	return _panel("movement", rows, "")


static func _ticks_panel(sources: Dictionary) -> Dictionary:
	var driver: Node = sources["driver"]
	if driver == null:
		return _panel("ticks", [], _missing(sources, ["driver"], "No data: no simulation driver in the scene."))
	if driver.get_tick() <= 0:
		return _panel("ticks", [["Tick", 0]], "No data: the simulation has not stepped yet.")
	var rows: Array = [["Tick", driver.get_tick()]]
	var stages: PackedFloat64Array = driver.get_stage_milliseconds()
	for i in mini(stages.size(), STAGE_NAMES.size()):
		rows.append(["Stage %s (ms)" % STAGE_NAMES[i], "%.3f" % stages[i]])
	rows.append(["Dropped steps (total)", driver.get_total_dropped_steps()])
	return _panel("ticks", rows, "")


static func _snapshot_panel(sources: Dictionary) -> Dictionary:
	var driver: Node = sources["driver"]
	if driver == null:
		return _panel("snapshot", [], _missing(sources, ["driver"], "No data: no simulation driver in the scene."))
	var count: int = driver.get_unit_count()
	if count == 0:
		return _panel("snapshot", [], "No data: the simulation has no units.")
	return _panel("snapshot", [
		["Units in snapshot", count],
		["Estimated packed bytes", count * SNAPSHOT_BYTES_PER_UNIT],
	], "")


static func _entities_panel(sources: Dictionary) -> Dictionary:
	var registry: Node = sources["registry"]
	var driver: Node = sources["driver"]
	if registry == null and driver == null:
		return _panel("entities", [], _missing(sources, ["registry", "driver"],
			"No data: no EntityRegistry or simulation driver in the scene."))
	var rows: Array = []
	if registry:
		rows.append(["Node entities", registry.live_count()])
	if driver:
		rows.append(["Simulated units", driver.get_unit_count()])
	return _panel("entities", rows, "")


## Turns every overlay found on or off (navigation and vision). Overlay flags only; nothing else
## changes. Returns how many overlays were switched.
static func set_overlays_enabled(sources: Dictionary, enabled: bool) -> int:
	var count := 0
	for overlay in sources["nav_overlays"] + sources["vision_overlays"]:
		var property := "enabled_in_editor" if Engine.is_editor_hint() and "enabled_in_editor" in overlay else "enabled_at_runtime"
		overlay.set(property, enabled)
		count += 1
	return count

