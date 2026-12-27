extends SceneTree
## #497 reproduction: Godot 4.8's C# bindings abort the engine ("gchandle.is_released()") when a cached
## C# Resource is handed back by load() after the .NET GC collected its wrapper. Each pass loads a map
## whose ground NavigationGridResource is a cached sub-resource, calls the grid, drops both, and builds
## throwaway grids so the GC runs between loads. Exits 0 when every load gave a usable grid and the
## process reaches the end; without the grid's keep-alive the engine aborts (signal 4 or 6) instead.
##
##   godot --headless --path godot --script res://../tools/repro/csharp-cached-resource.gd \
##       [-- <map.tres> <loads> <garbage per load>]
##
## tools/repro/run-csharp-cached-resource.sh runs it N times and counts the aborts. It prints the
## native object count, static memory and the managed heap every 500 loads, after draining the GC, so a
## growing line is a leak.

const GRID_SCRIPT := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const GC_SCRIPT := "res://tests/fixtures/DotnetGc.cs"
const DEFAULT_MAP := "res://demo/movement/movement_map.tres"
const LOADS_PER_FRAME := 125
const REPORT_EVERY := 500

var _map := DEFAULT_MAP
var _loads := 5000
var _garbage := 50
var _grid_script: Script
var _gc: RefCounted
var _done := 0
var _lost := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_map = args[0]
	if args.size() > 1:
		_loads = int(args[1])
	if args.size() > 2:
		_garbage = int(args[2])
	_grid_script = load(GRID_SCRIPT)
	# The GC helper is compiled in Debug builds only; without it the report has no managed heap.
	if ResourceLoader.exists(GC_SCRIPT):
		_gc = load(GC_SCRIPT).new()
	print("csharp-cached-resource: %s, %d loads, %d throwaway grids per load" % [_map, _loads, _garbage])


func _process(_delta: float) -> bool:
	for i in mini(LOADS_PER_FRAME, _loads - _done):
		var map: Resource = load(_map)
		var grid: Resource = null
		if map != null and "navigation_grids" in map:
			grid = map.navigation_grids.get(&"ground")
		if grid == null or not grid.has_grid():
			_lost += 1
		grid = null
		map = null
		for j in _garbage:
			var garbage: Resource = _grid_script.new()
			garbage = null
		# A full collection leaves the dropped grid's wrapper in the finalizer queue: the window in
		# which the next load() takes the cached grid back. The throwaway grids alone rarely reach it,
		# since the grid's wrapper is in generation 2 by then.
		if _gc != null:
			_gc.collect()
		_done += 1
		if _done % REPORT_EVERY == 0:
			_report()
	if _done < _loads:
		return false
	# Run the throwaway grids' finalizers now: left pending at quit, they race Godot's shutdown.
	if _gc != null:
		_gc.drain()
	print("csharp-cached-resource: %d loads, %d lost" % [_done, _lost])
	quit(1 if _lost > 0 else 0)
	return false


func _report() -> void:
	var managed := -1
	if _gc != null:
		_gc.drain()
		managed = _gc.managed_bytes(true)
	print("csharp-cached-resource: %5d loads, objects %d, resources %d, static %d KB, managed %d KB" % [
		_done,
		Performance.get_monitor(Performance.OBJECT_COUNT),
		Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
		Performance.get_monitor(Performance.MEMORY_STATIC) / 1024,
		managed / 1024 if managed >= 0 else -1,
	])
