extends Node
## Navigation overlay demo (M2-11): a 40x30 grid with walls and a costed patch, the runtime obstacle
## API, and the debug overlay with flow arrows and a path. Left click sets the flow goal and the path
## end; right click toggles a wall cell; hover shows the cell's cost, state, revision, and flow.

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const GRID_BACKEND := "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"
const RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"
const WIDTH := 40
const HEIGHT := 30

@export_enum("2D:2", "3D:3") var dimension := 2

var _runtime: Node
var _overlay: Node


func _ready() -> void:
	var cost := PackedInt32Array()
	cost.resize(WIDTH * HEIGHT)
	cost.fill(100)
	var blocked := PackedByteArray()
	blocked.resize(WIDTH * HEIGHT)
	var elevation := PackedFloat32Array()
	elevation.resize(WIDTH * HEIGHT)
	for y in HEIGHT:
		for x in WIDTH:
			if (x == 14 and y < 22) or (x == 26 and y > 8):
				blocked[y * WIDTH + x] = 1
			elif x > 16 and x < 24 and y > 10 and y < 18:
				cost[y * WIDTH + x] = 400
	var grid: Resource = load(GRID_RESOURCE).new()
	grid.set_cells(WIDTH, HEIGHT, 1.0, 8, Vector2.ZERO, cost, elevation, blocked)
	_runtime = load(RUNTIME).new()
	_runtime.set("Grid", grid)
	add_child(_runtime)
	var backend: Node = load(GRID_BACKEND).new()
	backend.set("Runtime", _runtime)
	add_child(backend)
	var profile := NavigationProfile.new()
	profile.dimension = dimension
	backend.prepare(profile, RID())

	if dimension == 2:
		var camera := Camera2D.new()
		camera.position = Vector2(WIDTH, HEIGHT) * 0.5
		camera.zoom = Vector2(24, 24)
		add_child(camera)
		_overlay = NavigationGridOverlay2D.new()
	else:
		var camera := Camera3D.new()
		add_child(camera)
		camera.look_at_from_position(Vector3(WIDTH * 0.5, 34, HEIGHT * 0.5 + 18), Vector3(WIDTH * 0.5, 0, HEIGHT * 0.5))
		_overlay = NavigationGridOverlay3D.new()
	add_child(_overlay)
	_overlay.runtime_path = _overlay.get_path_to(_runtime)
	_overlay.backend_path = _overlay.get_path_to(backend)
	_overlay.enabled_at_runtime = true
	_overlay.show_flow = true
	_overlay.show_path = true
	_overlay.flow_goal = Vector2(36.5, 4.5)
	_overlay.path_from = Vector2(2.5, 26.5)
	_overlay.path_to = _overlay.flow_goal


func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	var point: Vector2 = _overlay.hover_point
	if event.button_index == MOUSE_BUTTON_LEFT:
		_overlay.flow_goal = point
		_overlay.path_to = point
	elif event.button_index == MOUSE_BUTTON_RIGHT:
		var cell: Vector2i = _runtime.world_to_cell(point)
		_runtime.set_cells_blocked(Rect2i(cell, Vector2i.ONE), not _runtime.is_blocked(cell))
		_overlay.refresh()
