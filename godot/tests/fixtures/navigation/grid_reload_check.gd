extends SceneTree
## #398: loads a NavigationGridResource from a file again and again while the .NET GC runs, the way a
## map is loaded again after its last user was freed. The path after `--` is a MapDefinition (its
## ground grid is a cached sub-resource) or a grid file. Exits 0 when every load gives a usable grid;
## without the kept grids of NavigationGridResource the engine aborts ("gchandle.is_released()", #497).
## A full collection after each drop leaves the grid's wrapper in the finalizer queue, the window in
## which load() takes the cached grid back; the finalizers are drained before quitting, so throwaway
## grids still waiting for theirs cannot race Godot's shutdown ("Leaked unsafe reference").

const GRID_SCRIPT := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const GC_SCRIPT := "res://tests/fixtures/DotnetGc.cs"
const FRAMES := 40
const LOADS_PER_FRAME := 50
## Grids built in code per load, so the .NET heap fills and the GC runs between loads.
const GARBAGE_PER_LOAD := 10

var _path := ""
var _grid_script: Script
var _gc: RefCounted
var _frame := 0
var _lost := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("grid_reload_check: give a map or grid path after --")
		quit(2)
		return
	_path = args[0]
	_grid_script = load(GRID_SCRIPT)
	_gc = load(GC_SCRIPT).new()


func _process(_delta: float) -> bool:
	if _path.is_empty():
		return true
	for i in LOADS_PER_FRAME:
		var loaded: Resource = load(_path)
		var grid: Resource = loaded
		if loaded is MapDefinition:
			grid = (loaded as MapDefinition).navigation_grids.get(MovementDomain.GROUND)
		if grid == null or not grid.has_grid():
			_lost += 1
		grid = null
		loaded = null
		for j in GARBAGE_PER_LOAD:
			var garbage: Resource = _grid_script.new()
			garbage = null
		_gc.collect()
	_frame += 1
	if _frame < FRAMES:
		return false
	_gc.drain()
	print("grid_reload_check: %d loads, %d lost" % [FRAMES * LOADS_PER_FRAME, _lost])
	quit(1 if _lost > 0 else 0)
	return false
