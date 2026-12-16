class_name CrowdWorld
extends Node
## The choke-point crowd (M3-09): `unit_count` units (1,000 for the reference run) cross a wall
## through one gap, in 2D or 3D, with the framework's own movement path: grid paths (C-07), the
## MovementSystem (C-09) with neighbour lists from the spatial index (C-10) and the native or C#
## steering backend, and a FormationLayout (C-11) for every group order. The 2D and 3D worlds differ
## only in `dimension`: the same grid, spawn, orders, and movement code.
##
## Workload (fixed; changing it invalidates earlier crowd reports, so bump WORKLOAD_VERSION):
## - a WIDTH x HEIGHT grid of 1-unit cells; a wall WALL_THICKNESS cells thick at x = WALL_X with one
##   gap of GAP_WIDTH cells centred on the map; the map edge is the only other wall;
## - the units spawn in a seeded, jittered block on the left (`seed`);
## - leg 1 is one group order: FormationAssignment places every unit in a GRID FormationLayout around
##   RIGHT_ANCHOR, facing +x, and each unit moves to its slot. When every unit has finished, the next
##   leg orders the crowd back to LEFT_ANCHOR the same way, and so on (ping-pong).
## A leg ends when every unit has emitted movement_finished or movement_failed. A leg that is not over
## after LEG_TIME_LIMIT simulated seconds is a deadlock: step() returns an error and the world stops.
## A failed unit is also an error. legs records every finished leg.
##
## step() advances the world one fixed tick of `tick_delta`; with `auto_step`, _physics_process does
## it with the same fixed delta.

signal leg_completed(result: Dictionary)

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const GRID_BACKEND := "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"
const RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"
const WORKLOAD_VERSION := 1
const WIDTH := 128
const HEIGHT := 72
const WALL_X := 63
const WALL_THICKNESS := 2
const GAP_WIDTH := 8
const LEFT_ANCHOR := Vector2(30.0, 36.0)
const RIGHT_ANCHOR := Vector2(98.0, 36.0)
const SPAWN_ORIGIN := Vector2(8.0, 36.0)
const SPAWN_JITTER := 0.2
const SLOT_SPACING := 1.1
const LEG_TIME_LIMIT := 120.0
## FormationLayout.HARD_SLOT_LIMIT: one group order places at most this many units.
const MAX_UNITS := 1024
const STEERING_NAMES: Array[String] = ["auto", "managed", "native"]

@export_enum("2D:2", "3D:3") var dimension := 2
@export_range(1, 1024) var unit_count := 1000
@export var seed := 1
## MovementProfile.steering_backend for every unit: Auto (native when the extension is loaded),
## Managed (the C# stages and the C# spatial index), or Native (the C++ kernels and index).
@export_enum("Auto:0", "Managed:1", "Native:2") var steering_backend := MovementProfile.STEERING_AUTO
## Give every unit a primitive body (a triangle in 2D, a capsule in 3D). Off for headless tests.
@export var visible_units := true
@export var auto_step := true
@export var tick_delta := 1.0 / 30.0
## Simulated seconds a leg may take before it counts as a deadlock (tests lower it).
@export var leg_time_limit := LEG_TIME_LIMIT

var movement: MovementSystem
var navigation: Node
var profile: MovementProfile
var layout: FormationLayout
var units: Array[Node] = []
var registry: EntityRegistry
## Finished legs: {leg, ticks, seconds, finished, failed}.
var legs: Array[Dictionary] = []
var leg := 0
var leg_ticks := 0
var total_ticks := 0
var finished := 0
var failed := 0
## Units that emitted movement_finished in the current leg, by unit index.
var _done := PackedByteArray()
var _error := ""
var _built := false


func _ready() -> void:
	if not _built:
		var error := build()
		if not error.is_empty():
			_error = error
			push_error("CrowdWorld: " + error)


func _physics_process(_delta: float) -> void:
	if auto_step and _built and _error.is_empty():
		var error := step()
		if not error.is_empty():
			push_error("CrowdWorld: " + error)


## Builds the grid, the movement system, and the units, then issues the first group order. Returns ""
## or the error. Call it once, after the world is ready in the tree (the units register with the
## EntityRegistry when they are ready); _ready calls it otherwise, and keeps its error for get_error().
func build() -> String:
	if _built:
		return "already built"
	if unit_count < 1 or unit_count > MAX_UNITS:
		return "unit_count must be 1..%d (is %d)" % [MAX_UNITS, unit_count]
	if not dimension in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		return "dimension must be 2 or 3 (is %d)" % dimension
	_built = true
	registry = EntityRegistry.new()
	add_child(registry)
	var runtime := _build_grid()
	navigation = load(GRID_BACKEND).new()
	navigation.set("Runtime", runtime)
	add_child(navigation)
	var navigation_profile := NavigationProfile.new()
	navigation_profile.dimension = dimension
	navigation.prepare(navigation_profile, RID())
	movement = MovementSystem.new()
	movement.navigation_backend = navigation
	movement.auto_step = false
	add_child(movement)
	profile = make_profile(steering_backend)
	var rows := spawn_rows(unit_count)
	layout = FormationLayout.new()
	layout.kind = FormationLayout.Kind.GRID
	layout.spacing = SLOT_SPACING
	layout.ranks = rows
	layout.max_slots = MAX_UNITS
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var shared_body: Resource = _body_resource()
	for index in unit_count:
		var cell := Vector2(floorf(float(index) / rows), index % rows)
		var jitter := Vector2(rng.randf_range(-SPAWN_JITTER, SPAWN_JITTER), rng.randf_range(-SPAWN_JITTER, SPAWN_JITTER))
		var start := SPAWN_ORIGIN + Vector2(cell.x + 0.5, cell.y - rows * 0.5 + 0.5) + jitter
		units.append(_spawn(start, shared_body))
	_done.resize(unit_count)
	if visible_units:
		_build_scenery()
	_start_leg()
	return ""


## The crowd's MovementProfile: the same values in 2D and 3D (grid units), with `steering` as
## steering_backend.
static func make_profile(steering: int) -> MovementProfile:
	var crowd_profile := MovementProfile.new()
	crowd_profile.max_speed = 4.0
	crowd_profile.max_acceleration = 20.0
	crowd_profile.agent_radius = 0.4
	crowd_profile.separation_radius = 1.0
	crowd_profile.separation_weight = 1.0
	crowd_profile.waypoint_tolerance = 0.5
	crowd_profile.arrival_radius = 2.0
	crowd_profile.steering_backend = steering
	return crowd_profile


## Rows of the spawn block and ranks of the formation for `count` units: about 1.6 columns per row.
static func spawn_rows(count: int) -> int:
	return maxi(1, ceili(sqrt(count / 1.6)))


## Advances one fixed tick. Returns "" or the error (deadlock or failed units); after an error the
## world stops stepping.
func step() -> String:
	if not _error.is_empty():
		return _error
	if not _built:
		return "not built"
	movement.step(tick_delta)
	leg_ticks += 1
	total_ticks += 1
	if finished + failed >= unit_count:
		var result := get_leg_result()
		legs.append(result)
		leg_completed.emit(result)
		if failed > 0:
			_error = "leg %d: %d of %d units failed to move" % [leg, failed, unit_count]
			return _error
		_start_leg()
	elif leg_ticks * tick_delta > leg_time_limit:
		_error = "deadlock: leg %d not over after %.0f s; %d of %d units finished, %d failed" % [
			leg, leg_time_limit, finished, unit_count, failed]
	return _error


## The current leg: {leg, ticks, seconds, finished, failed}.
func get_leg_result() -> Dictionary:
	return {"leg": leg, "ticks": leg_ticks, "seconds": leg_ticks * tick_delta, "finished": finished, "failed": failed}


## Adds the fixed camera that frames the whole map (a Camera2D or Camera3D by dimension; the same
## view every run) and, for 3D, a light. The wall and floor come with build() when visible_units is on.
func add_fixed_camera() -> void:
	if dimension == SpatialDimension.DIM_2D:
		var camera := Camera2D.new()
		camera.position = Vector2(WIDTH, HEIGHT) * 0.5
		var viewport := get_viewport().get_visible_rect().size
		camera.zoom = Vector2.ONE * minf(viewport.x / WIDTH, viewport.y / HEIGHT)
		add_child(camera)
		camera.make_current()
		return
	var camera_3d := Camera3D.new()
	camera_3d.position = Vector3(WIDTH * 0.5, 78.0, HEIGHT * 0.5 + 62.0)
	camera_3d.fov = 45.0
	camera_3d.far = 400.0
	add_child(camera_3d)
	camera_3d.look_at(Vector3(WIDTH * 0.5, 0.0, HEIGHT * 0.5))
	camera_3d.make_current()
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-60.0, 20.0, 0.0)
	add_child(sun)


func is_built() -> bool:
	return _built


func get_error() -> String:
	return _error


## "native" or "managed": where the crowd's desired velocities and neighbour lists run.
func get_steering_implementation() -> String:
	var backend: Node = _movement_backend()
	return backend.get_steering_backend() if backend != null else STEERING_NAMES[steering_backend]


## "native" or "managed": the spatial index behind the crowd's neighbour lists.
func get_neighbor_index_implementation() -> String:
	var backend: Node = _movement_backend()
	return backend.get_neighbor_index_backend() if backend != null else "unknown"


## Switches every unit between steering backends while running (the comparison switch).
func set_steering_backend(value: int) -> void:
	steering_backend = value
	if profile != null:
		profile.steering_backend = value


## The units' positions on the simulation plane, in unit order.
func get_positions() -> PackedVector2Array:
	var positions := PackedVector2Array()
	for unit in units:
		positions.append(unit.spatial.get_sim_position())
	return positions


func _start_leg() -> void:
	leg += 1
	leg_ticks = 0
	finished = 0
	failed = 0
	_done.fill(0)
	var anchor := RIGHT_ANCHOR if leg % 2 == 1 else LEFT_ANCHOR
	var facing := Vector2.RIGHT if leg % 2 == 1 else Vector2.LEFT
	var ids: Array[int] = []
	var by_id := {}
	for index in units.size():
		ids.append(units[index].entity_id)
		by_id[units[index].entity_id] = index
	var is_3d := dimension == SpatialDimension.DIM_3D
	var plan := FormationAssignment.plan(layout, ids, registry.view(),
		Vector3(anchor.x, 0.0, anchor.y) if is_3d else anchor, Vector3(facing.x, 0.0, facing.y) if is_3d else facing)
	for id: int in plan.targets:
		units[by_id[id]].move(plan.targets[id])
	for id: int in plan.unassigned + plan.skipped:
		_on_failed(&"unassigned", by_id.get(id, -1))


func _on_finished(index: int) -> void:
	if index >= 0 and _done[index] == 0:
		_done[index] = 1
		finished += 1


func _on_failed(_reason: StringName, index: int) -> void:
	if index >= 0 and _done[index] == 0:
		_done[index] = 2
		failed += 1


func _movement_backend() -> Node:
	if movement == null:
		return null
	for child in movement.get_children():
		if child.has_method("get_steering_backend"):
			return child
	return null


func _build_grid() -> Node:
	var cost := PackedInt32Array()
	cost.resize(WIDTH * HEIGHT)
	cost.fill(100)
	var blocked := PackedByteArray()
	blocked.resize(WIDTH * HEIGHT)
	var elevation := PackedFloat32Array()
	elevation.resize(WIDTH * HEIGHT)
	var gap_start := floori((HEIGHT - GAP_WIDTH) * 0.5)
	for y in HEIGHT:
		if y >= gap_start and y < gap_start + GAP_WIDTH:
			continue
		for x in range(WALL_X, WALL_X + WALL_THICKNESS):
			blocked[y * WIDTH + x] = 1
	var grid: Resource = load(GRID_RESOURCE).new()
	grid.set_cells(WIDTH, HEIGHT, 1.0, 8, Vector2.ZERO, cost, elevation, blocked)
	var runtime: Node = load(RUNTIME).new()
	runtime.set("Grid", grid)
	add_child(runtime)
	return runtime


## The floor and the two wall blocks around the gap, as primitive shapes (no art).
func _build_scenery() -> void:
	var gap_start := floori((HEIGHT - GAP_WIDTH) * 0.5)
	var floor_rect := Rect2(0, 0, WIDTH, HEIGHT)
	var walls: Array[Rect2] = [
		Rect2(WALL_X, 0, WALL_THICKNESS, gap_start),
		Rect2(WALL_X, gap_start + GAP_WIDTH, WALL_THICKNESS, HEIGHT - gap_start - GAP_WIDTH),
	]
	if dimension == SpatialDimension.DIM_2D:
		var ground := Polygon2D.new()
		ground.polygon = PackedVector2Array([floor_rect.position, Vector2(WIDTH, 0), Vector2(WIDTH, HEIGHT), Vector2(0, HEIGHT)])
		ground.color = Color(0.13, 0.15, 0.18)
		ground.z_index = -2
		add_child(ground)
		for wall in walls:
			var block := Polygon2D.new()
			block.polygon = PackedVector2Array([wall.position, Vector2(wall.end.x, wall.position.y), wall.end, Vector2(wall.position.x, wall.end.y)])
			block.color = Color(0.55, 0.5, 0.42)
			block.z_index = -1
			add_child(block)
		return
	var ground_3d := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(WIDTH, HEIGHT)
	ground_3d.mesh = plane
	ground_3d.position = Vector3(WIDTH * 0.5, 0.0, HEIGHT * 0.5)
	add_child(ground_3d)
	for wall in walls:
		var block_3d := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(wall.size.x, 2.0, wall.size.y)
		block_3d.mesh = box
		block_3d.position = Vector3(wall.get_center().x, 1.0, wall.get_center().y)
		add_child(block_3d)


func _body_resource() -> Resource:
	if not visible_units or dimension == SpatialDimension.DIM_2D:
		return null
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.35
	capsule.height = 1.0
	capsule.radial_segments = 8
	capsule.rings = 2
	return capsule


func _spawn(start: Vector2, body_mesh: Resource) -> Node:
	var unit: Node
	if dimension == SpatialDimension.DIM_2D:
		var unit_2d := UnitEntity2D.new()
		unit_2d.movement_profile = profile
		unit_2d.position = start
		if visible_units:
			var body := Polygon2D.new()
			body.polygon = PackedVector2Array([Vector2(0.4, 0), Vector2(-0.3, 0.28), Vector2(-0.3, -0.28)])
			body.color = Color(0.95, 0.55, 0.2)
			unit_2d.add_child(body)
		unit = unit_2d
	else:
		var unit_3d := UnitEntity.new()
		unit_3d.movement_profile = profile
		unit_3d.position = Vector3(start.x, 0.0, start.y)
		if visible_units:
			var body := MeshInstance3D.new()
			body.mesh = body_mesh
			body.position.y = 0.5
			unit_3d.add_child(body)
		unit = unit_3d
	unit.name = "Unit%04d" % units.size()
	add_child(unit)
	var index := units.size()
	unit.movement_finished.connect(_on_finished.bind(index))
	unit.movement_failed.connect(_on_failed.bind(index))
	return unit
