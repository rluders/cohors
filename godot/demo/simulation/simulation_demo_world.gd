class_name SimulationDemoWorld
extends Node
## The 5,000-unit simulation demo world (M4-09; C-12, C-13, C-14; E-09): units live in a SimulationWorld
## (through the SimulationFacade), are written to a snapshot once per tick, and are drawn by ONE
## MultiMesh in 2D or 3D. There is no Node per unit. Selection and orders go through the
## SelectionManager and CommandManager by EntityId and the world's spatial index (M4-06). The 2D and 3D
## worlds differ only in `dimension`: same grid, spawn, orders, and simulation. Interactive worlds publish
## the order lifecycle events on `order_events` after each tick, and a RouteMarkers2D / RouteMarkers3D
## draws the queued waypoints of the selected units (#311).
##
## Workload (fixed; changing it invalidates earlier reports, so bump WORKLOAD_VERSION):
## - a WIDTH x HEIGHT grid of 1-unit cells; a wall WALL_THICKNESS cells thick at x = WALL_X with one gap
##   (cells GAP_FIRST..GAP_LAST) centred in it; the map edge is the only other wall;
## - the units start in a block of COLUMNS per row on the left, SPACING apart, with a seeded jitter;
## - leg 1 is one batched group order that sends unit k to slot k of the mirrored block on the right;
##   leg 2 sends every unit back to its start slot, and so on (ping-pong). A leg ends when
##   ARRIVED_SHARE of the units are within ARRIVAL_DISTANCE of their slot, or after LEG_TIME_LIMIT
##   simulated seconds (the leg is then recorded as timed out and the next one starts: a choke point
##   with thousands of units can jam, and that is a result, not an error).
## - the camera is fixed;
## - above LANE_UNITS units (the most one map holds) the grid holds `lanes` copies of that map, stacked on y
##   and split by a DIVIDER-cell wall, each with its own wall, gap, and slots; the units are split evenly.
##   With one lane the workload is exactly the version 1 one.
##
## step() advances one fixed 30 Hz tick: the simulation step, then the snapshot write, each timed.
## present() updates the MultiMesh once. With `auto_step`, _process runs whole ticks from frame time (capped
## catch-up) and presents once per frame at the accumulator's alpha.

signal leg_completed(result: Dictionary)

const WORKLOAD_VERSION := 1
const WIDTH := 256
const HEIGHT := 128
const WALL_X := 128
const WALL_THICKNESS := 2
const GAP_FIRST := 56
const GAP_LAST := 72
const COLUMNS := 80
const SPACING := 1.5
const LEFT_ORIGIN := Vector2(2.5, 2.5)
const RIGHT_ORIGIN := Vector2(132.5, 2.5)
const SPAWN_JITTER := 0.2
const ARRIVAL_DISTANCE := 3.0
const ARRIVED_SHARE := 0.9
const CHECK_EVERY_TICKS := 30
const LEG_TIME_LIMIT := 240.0
const UNIT_RADIUS := 0.45
## Rows of the spawn block that fit the 128-cell grid (the last row, with jitter, stays below y = 128):
## 84 rows x COLUMNS. A larger block would put starts and slots outside the map, where no path exists.
const LANE_UNITS := 6720
## 60,480 units: the most whole lanes under the MultiMesh backends' MAX_INSTANCES (65,536).
const MAX_LANES := 9
const MAX_UNITS := LANE_UNITS * MAX_LANES
## Blocked rows between two lanes.
const DIVIDER := 2
const TEAM_COUNT := 2
const TICK_RATE := 30.0
const MAX_CATCH_UP_STEPS := 5
const STAGE_NAMES: Array[String] = ["commands", "navigation_intent", "steering", "movement", "post_step"]

@export_enum("2D:2", "3D:3") var dimension := 2
@export_range(1, 60480) var unit_count := 5000
@export var seed := 1
## Step from frame time (the demo). Off, the caller drives step() and present() (tests, benchmarks).
@export var auto_step := true
## Add the floor, the wall blocks, and the colours (off for headless runs).
@export var scenery := true
## Add the SelectionManager and CommandManager (the demo; off for benchmarks).
@export var interactive := false

var sim: SimulationFacade
var feed := MultiMeshFeed.new()
var backend: Node
var selection: SelectionManager
var commands: CommandManager
## E-03 order events of the interactive world (CommandManager ingress and SimulationFacade lifecycle).
var order_events: EventChannel
## The RouteMarkers2D or RouteMarkers3D of the interactive world.
var route_markers: Node
## The unit IDs in creation order.
var ids := PackedInt64Array()
## Finished legs: {leg, ticks, seconds, arrived, timed_out}.
var legs: Array[Dictionary] = []
## Lanes of the map: 1 up to LANE_UNITS units.
var lanes := 1
var leg := 0
var leg_ticks := 0
var total_ticks := 0
var arrived := 0
## Last-tick costs in microseconds.
var last_sim_usec := 0
## The cost of the very first step in usec: every unit's first path query happens there.
var first_step_usec := 0
var last_snapshot_usec := 0
var last_present_usec := 0
## Last-tick simulation stage costs in microseconds, in STAGE_NAMES order.
var last_stage_usec := PackedFloat64Array()

var _targets := PackedVector2Array()
var _starts := PackedVector2Array()
var _error := ""
var _built := false
var _tick_samples: Array = []
var _accumulator := 0.0


func _process(delta: float) -> void:
	if not (_built and auto_step and _error.is_empty()):
		return
	# The demo steps itself: whole fixed ticks from frame time, each one written to the snapshot, so a frame
	# that runs several ticks (catch-up) still leaves the last two consecutive states for interpolation.
	_accumulator += delta
	var interval := 1.0 / TICK_RATE
	var steps := 0
	while _accumulator >= interval and steps < MAX_CATCH_UP_STEPS and _error.is_empty():
		step()
		_accumulator -= interval
		steps += 1
	if steps == MAX_CATCH_UP_STEPS:
		_accumulator = fmod(_accumulator, interval)
	present(clampf(_accumulator / interval, 0.0, 1.0))


## Builds the simulation, the units, and the presentation, then orders the first leg. Returns "" or the
## error. Call it once, with the world in the tree.
func build() -> String:
	if _built:
		return "already built"
	if unit_count < 1 or unit_count > MAX_UNITS:
		return "unit_count must be 1..%d (is %d)" % [MAX_UNITS, unit_count]
	if not dimension in [SpatialDimension.DIM_2D, SpatialDimension.DIM_3D]:
		return "dimension must be 2 or 3 (is %d)" % dimension
	_built = true
	lanes = lane_count(unit_count)
	sim = SimulationFacade.new()
	# The world drives the steps itself (step()), in both modes, so the driver never steps from frame time.
	sim.driver.set(&"Paused", true)
	# The snapshot is indexed by the ID's slot, so the simulated IDs start at slot 0 (the driver's default
	# keeps them clear of Node entity IDs; this demo has none, special units arrive with M5).
	sim.driver.set(&"FirstIndex", 0)
	add_child(sim)
	var profile := MovementProfile.new()
	profile.max_speed = 4.0
	profile.max_acceleration = 20.0
	profile.agent_radius = 0.4
	profile.separation_radius = 1.0
	profile.separation_weight = 1.0
	profile.waypoint_tolerance = 0.5
	profile.arrival_radius = 2.0
	if not sim.prepare(profile):
		return "the movement profile was rejected"
	if not sim.prepare_navigation(WIDTH, map_height(lanes), 1.0, _blocked_cells()):
		return "the navigation grid was rejected"
	_starts = _spawn_positions()
	ids = sim.create_units(_starts)
	if ids.size() != unit_count:
		return "the simulation created %d of %d units" % [ids.size(), unit_count]
	feed.set_team_colors([Color(0.0, 0.61, 0.92), Color(0.92, 0.35, 0.1)])
	_build_backend()
	if interactive:
		_build_input()
	if scenery:
		_build_scenery()
	_publish()
	present(1.0)
	_start_leg()
	return ""


## Advances one fixed tick: the simulation step, then the snapshot write. Returns "" or the error.
func step() -> String:
	if not _error.is_empty():
		return _error
	if not _built:
		return "not built"
	var started := Time.get_ticks_usec()
	sim.step_once()
	last_sim_usec = Time.get_ticks_usec() - started
	if total_ticks == 0:
		first_step_usec = last_sim_usec
	_read_stage_costs()
	if order_events != null:
		sim.emit_order_events(order_events)
	_publish()
	if not auto_step:
		_tick_samples.append(last_sim_usec + last_snapshot_usec)
	leg_ticks += 1
	total_ticks += 1
	if leg_ticks % CHECK_EVERY_TICKS == 0:
		_check_leg()
	return _error


## Updates the MultiMesh once at interpolation `alpha`. Returns the instance count shown.
func present(alpha: float) -> int:
	var shown: int = backend.update(alpha)
	last_present_usec = backend.last_update_usec
	return shown


## Tick samples (usec: simulation step plus snapshot write) since the last call, for the harness.
func drain_tick_samples() -> Array:
	var samples := _tick_samples
	_tick_samples = []
	return samples


func is_built() -> bool:
	return _built


func get_error() -> String:
	return _error


## "native", "mixed" or "managed": where steering and path queries run.
func get_kernel_backend() -> String:
	return sim.get_kernel_backend()


## Units within ARRIVAL_DISTANCE of their slot in the current leg, counted from a snapshot.
func count_arrived() -> int:
	var snapshot := sim.get_snapshot()
	var positions: PackedVector2Array = snapshot.get_positions()
	var count := 0
	for i in positions.size():
		if positions[i].distance_squared_to(_targets[i]) <= ARRIVAL_DISTANCE * ARRIVAL_DISTANCE:
			count += 1
	return count


## The slot of unit `index` in the block at `origin`.
static func slot(index: int, origin: Vector2) -> Vector2:
	return origin + Vector2(index % COLUMNS, index / COLUMNS) * SPACING


## Lanes of the map for `count` units: one per LANE_UNITS.
static func lane_count(count: int) -> int:
	return maxi(1, ceili(float(count) / LANE_UNITS))


## Rows of the grid with `lane_total` lanes: HEIGHT per lane, DIVIDER between two lanes.
static func map_height(lane_total: int) -> int:
	return lane_total * HEIGHT + (lane_total - 1) * DIVIDER


## The slot of unit `index` of this world in its lane's block at `origin` (a lane 0 point).
func unit_slot(index: int, origin: Vector2) -> Vector2:
	var per_lane := ceili(float(unit_count) / lanes)
	return slot(index % per_lane, origin) + Vector2(0.0, (index / per_lane) * (HEIGHT + DIVIDER))


## Adds the fixed camera that frames the whole map (the same view every run) and, for 3D, a light.
func add_fixed_camera() -> void:
	var height := map_height(lanes)
	var extra := height - HEIGHT
	if dimension == SpatialDimension.DIM_2D:
		var camera := Camera2D.new()
		camera.position = Vector2(WIDTH, height) * 0.5
		var viewport := get_viewport().get_visible_rect().size
		camera.zoom = Vector2.ONE * minf(viewport.x / WIDTH, viewport.y / height)
		add_child(camera)
		camera.make_current()
		return
	var camera_3d := Camera3D.new()
	camera_3d.position = Vector3(WIDTH * 0.5, 170.0 + extra, height * 0.5 + 105.0 + extra)
	camera_3d.fov = 45.0
	camera_3d.far = 600.0 + 2.0 * extra
	add_child(camera_3d)
	camera_3d.look_at(Vector3(WIDTH * 0.5, 0.0, height * 0.5))
	camera_3d.make_current()
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-60.0, 20.0, 0.0)
	add_child(sun)


## Node count in the whole tree: the demo has no per-unit nodes, so it does not grow with unit_count.
func node_count() -> int:
	return get_tree().get_node_count()


## Facts the report records (workload manifest).
func describe() -> Dictionary:
	return {
		"schema": "cohors.simulation_demo_manifest",
		"version": WORKLOAD_VERSION,
		"dimension": "2d" if dimension == SpatialDimension.DIM_2D else "3d",
		"unit_count": unit_count,
		"seed": seed,
		"tick_hz": int(TICK_RATE),
		"kernels": get_kernel_backend() if _built else "unknown",
		"map": {"cells": [WIDTH, map_height(lanes)], "lanes": lanes, "wall_x": WALL_X, "wall_thickness": WALL_THICKNESS,
			"gap_cells": [GAP_FIRST, GAP_LAST]},
		"orders": {"pattern": "ping_pong", "columns": COLUMNS, "spacing": SPACING,
			"left_origin": [LEFT_ORIGIN.x, LEFT_ORIGIN.y], "right_origin": [RIGHT_ORIGIN.x, RIGHT_ORIGIN.y],
			"arrived_share": ARRIVED_SHARE, "arrival_distance": ARRIVAL_DISTANCE},
		"leg_time_limit_s": LEG_TIME_LIMIT,
		"legs": legs.duplicate(),
		"current_leg": {"leg": leg, "ticks": leg_ticks, "arrived": arrived},
		"ticks": total_ticks,
		"first_step_ms": first_step_usec / 1000.0,
		"instances": backend.instance_count() if backend != null else 0,
		"capacity": backend.capacity if backend != null else 0,
		"buffer_bytes": 3 * backend.buffer_bytes() if backend != null else 0,
		"node_count": node_count() if is_inside_tree() else 0,
		"error": _error,
	}


func _publish() -> void:
	var started := Time.get_ticks_usec()
	feed.publish_world(sim.driver, UNIT_RADIUS, TEAM_COUNT, 1.0 if dimension == SpatialDimension.DIM_2D else -1.0)
	last_snapshot_usec = Time.get_ticks_usec() - started


func _read_stage_costs() -> void:
	var ms := sim.get_stage_milliseconds()
	last_stage_usec.resize(ms.size())
	for i in ms.size():
		last_stage_usec[i] = ms[i] * 1000.0


func _check_leg() -> void:
	arrived = count_arrived()
	var timed_out := leg_ticks / TICK_RATE >= LEG_TIME_LIMIT
	if arrived >= int(ceil(unit_count * ARRIVED_SHARE)) or timed_out:
		var result := {"leg": leg, "ticks": leg_ticks, "seconds": leg_ticks / TICK_RATE, "arrived": arrived,
			"timed_out": timed_out and arrived < int(ceil(unit_count * ARRIVED_SHARE))}
		legs.append(result)
		leg_completed.emit(result)
		_start_leg()


## One batched group order: unit k goes to its slot of the far block (odd legs) or back to its start
## (even legs); one row per unit, one boundary call.
func _start_leg() -> void:
	leg += 1
	leg_ticks = 0
	arrived = 0
	_targets.resize(unit_count)
	var offsets := PackedInt32Array()
	offsets.resize(unit_count + 1)
	for i in unit_count:
		_targets[i] = unit_slot(i, RIGHT_ORIGIN) if leg % 2 == 1 else _starts[i]
		offsets[i + 1] = i + 1
	sim.submit_move_orders(ids, offsets, _targets)


func _spawn_positions() -> PackedVector2Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var positions := PackedVector2Array()
	positions.resize(unit_count)
	for i in unit_count:
		var jitter := Vector2(rng.randf_range(-SPAWN_JITTER, SPAWN_JITTER), rng.randf_range(-SPAWN_JITTER, SPAWN_JITTER))
		positions[i] = unit_slot(i, LEFT_ORIGIN) + jitter
	return positions


func _blocked_cells() -> PackedByteArray:
	var blocked := PackedByteArray()
	blocked.resize(WIDTH * map_height(lanes))
	for lane in lanes:
		var top := lane * (HEIGHT + DIVIDER)
		for y in HEIGHT:
			if y >= GAP_FIRST and y <= GAP_LAST:
				continue
			for x in range(WALL_X, WALL_X + WALL_THICKNESS):
				blocked[(top + y) * WIDTH + x] = 1
		if lane > 0:
			for cell in range((top - DIVIDER) * WIDTH, top * WIDTH):
				blocked[cell] = 1
	return blocked


func _build_backend() -> void:
	if dimension == SpatialDimension.DIM_2D:
		var backend_2d := MultiMeshPresentation2D.new()
		backend_2d.setup(_triangle_mesh(), feed)
		backend = backend_2d
	else:
		var backend_3d := MultiMeshPresentation3D.new()
		var mesh := SphereMesh.new()
		mesh.radius = 1.0
		mesh.height = 2.0
		mesh.radial_segments = 8
		mesh.rings = 4
		if scenery:
			mesh.material = MultiMeshPresentation3D.default_material()
		backend_3d.setup(mesh, feed)
		backend = backend_3d
	backend.name = "Units"
	add_child(backend)


## A unit-radius triangle pointing along +x (the facing).
static func _triangle_mesh() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector2Array([Vector2(1.0, 0.0), Vector2(-0.7, 0.6), Vector2(-0.7, -0.6)])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _build_input() -> void:
	add_child(EntityRegistry.new())
	var selection_channel := EventChannel.new()
	selection = SelectionManager.new()
	selection.selection_events = selection_channel
	selection.simulation = sim
	add_child(selection)
	order_events = EventChannel.new()
	commands = CommandManager.new()
	commands.selection_events = selection_channel
	commands.order_events = order_events
	commands.simulation = sim
	add_child(commands)
	if dimension == SpatialDimension.DIM_2D:
		var markers_2d := RouteMarkers2D.new()
		markers_2d.line_width = 0.25
		markers_2d.marker_radius = 1.0
		markers_2d.font_size = 2
		route_markers = markers_2d
	else:
		var markers_3d := RouteMarkers3D.new()
		markers_3d.marker_radius = 1.2
		markers_3d.label_offset = 2.0
		markers_3d.label_pixel_size = 0.06
		route_markers = markers_3d
	route_markers.name = "RouteMarkers"
	route_markers.simulation = sim
	route_markers.selection_events = selection_channel
	route_markers.order_events = order_events
	add_child(route_markers)


## The floor and the wall blocks around the gap, as primitive shapes (no art).
func _build_scenery() -> void:
	var height := map_height(lanes)
	var walls: Array[Rect2] = []
	for lane in lanes:
		var top := lane * (HEIGHT + DIVIDER)
		walls.append(Rect2(WALL_X, top, WALL_THICKNESS, GAP_FIRST))
		walls.append(Rect2(WALL_X, top + GAP_LAST + 1, WALL_THICKNESS, HEIGHT - GAP_LAST - 1))
		if lane > 0:
			walls.append(Rect2(0, top - DIVIDER, WIDTH, DIVIDER))
	if dimension == SpatialDimension.DIM_2D:
		var ground := Polygon2D.new()
		ground.polygon = PackedVector2Array([Vector2.ZERO, Vector2(WIDTH, 0), Vector2(WIDTH, height), Vector2(0, height)])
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
	plane.size = Vector2(WIDTH, height)
	ground_3d.mesh = plane
	ground_3d.position = Vector3(WIDTH * 0.5, 0.0, height * 0.5)
	add_child(ground_3d)
	for wall in walls:
		var block_3d := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(wall.size.x, 2.0, wall.size.y)
		block_3d.mesh = box
		block_3d.position = Vector3(wall.get_center().x, 1.0, wall.get_center().y)
		add_child(block_3d)
