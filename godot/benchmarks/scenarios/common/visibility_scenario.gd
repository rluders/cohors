extends RefCounted
## Benchmark-only adapter that reuses an existing 3D workload while changing only the camera's view.
## The camera is calibrated against the starting unit centres; scenario ticking and movement remain untouched.

const CAMERA_FRACTIONS := {"all": 1.0, "75": 0.75, "50": 0.5, "25": 0.25}
const CROWD_SCENARIO := "res://benchmarks/scenarios/crowd_3d.gd"
const SIMULATION_SCENARIO := "res://benchmarks/scenarios/simulation_demo_3d.gd"

var _path_kind := ""
var _inner: Object
var _inner_options: Dictionary = {}
var _view := "all"
var _camera: Camera3D
var _camera_fov := 45.0
var _visible_at_calibration := 0
var _view_setup_usec := 0
var _last_tick_usec := 0
var _screenshot_path := ""
var _screenshot_error := ""
var _screenshot_queued := false


func set_path_kind(kind: String) -> void:
	_path_kind = kind


func configure(options: Dictionary) -> String:
	if _path_kind not in ["crowd", "simulation"]:
		return "visibility scenario path kind must be crowd or simulation"
	_view = String(options.get("variant", "all"))
	if not CAMERA_FRACTIONS.has(_view):
		return "variant must be one of all, 75, 50, or 25"
	_inner_options = options.duplicate()
	_inner_options.erase("variant")
	var probe: Object = _new_inner()
	return probe.configure(_inner_options)


func get_id() -> String:
	return "visibility_%s_3d_%s" % [_path_kind, _view]


func get_dimension() -> String:
	return "3d"


func get_unit_count() -> int:
	return _inner.get_unit_count() if _inner != null else int(_inner_options.get("unit_count", 0))


func setup(root: Node, seed: int) -> String:
	_inner = _new_inner()
	var error: String = _inner.configure(_inner_options)
	if not error.is_empty():
		return error
	error = _inner.setup(root, seed)
	if not error.is_empty():
		return error
	if _path_kind == "simulation":
		_apply_camera_view()
	return ""


func tick() -> String:
	if _inner == null:
		return "visibility scenario is not set up"
	var started := Time.get_ticks_usec()
	var error: String = _inner.tick()
	if error.is_empty() and _camera == null:
		# CrowdScenario creates its camera on the first tick, after CrowdWorld._ready has built the units.
		_apply_camera_view()
	_last_tick_usec = Time.get_ticks_usec() - started
	return error


func get_system_timings() -> Dictionary:
	return _inner.get_system_timings() if _inner != null else {}


func drain_tick_samples() -> Array:
	if _inner != null and _inner.has_method("drain_tick_samples"):
		return _inner.drain_tick_samples()
	# The harness divides these samples by 1000, so report microseconds (C-20).
	var sample := float(_last_tick_usec)
	_last_tick_usec = 0
	return [sample]


func get_load_ms() -> float:
	return _inner.get_load_ms() if _inner != null and _inner.has_method("get_load_ms") else -1.0


func get_manifest() -> Dictionary:
	var manifest: Dictionary = _inner.get_manifest() if _inner != null else {}
	manifest["scenario"] = get_id()
	manifest["visibility_test"] = {
		"requested_visible_fraction": CAMERA_FRACTIONS[_view],
		"calibrated_visible_units": _visible_at_calibration,
		"calibrated_visible_fraction": float(_visible_at_calibration) / maxf(1.0, float(get_unit_count())),
		"camera_fov_degrees": _camera_fov,
		"camera_setup_ms": _view_setup_usec / 1000.0,
		"frustum_metric": "unit centre projected inside the viewport; does not model occlusion",
		"screenshot": _screenshot_path,
		"screenshot_error": _screenshot_error,
	}
	return manifest


func get_population_state() -> Dictionary:
	if _inner == null or _camera == null:
		return {"idle_units": 0, "pending_path_units": 0, "ordered_moving_units": 0,
			"moving_units": 0, "visible_units": 0}
	var state: Dictionary
	if _path_kind == "crowd":
		state = _node_state()
	else:
		state = _simulation_state()
	state["visible_units"] = _visible_count(_camera, _unit_centres())
	state["visible_fraction"] = float(state.visible_units) / maxf(1.0, float(get_unit_count()))
	return state


func teardown() -> void:
	if _inner != null:
		_inner.teardown()
	_inner = null
	_camera = null


func _new_inner() -> Object:
	return load(CROWD_SCENARIO if _path_kind == "crowd" else SIMULATION_SCENARIO).new()


func _apply_camera_view() -> void:
	if _inner == null:
		return
	var world: Node = _inner._world
	if world == null or not is_instance_valid(world):
		return
	var viewport := world.get_viewport()
	_camera = viewport.get_camera_3d()
	if _camera == null:
		# Headless inner scenarios skip scenery and their fixed camera; add the same one so the
		# view calibration and manifest can be checked without opening a window.
		world.add_fixed_camera()
		_camera = viewport.get_camera_3d()
	if _camera == null:
		return
	var centres := _unit_centres()
	if centres.is_empty():
		return
	var target := roundi(float(centres.size()) * CAMERA_FRACTIONS[_view])
	var start_usec := Time.get_ticks_usec()
	if _view != "all" or _visible_count(_camera, centres) < centres.size():
		var lower := 1.0
		var upper := 120.0
		var best_fov := _camera.fov
		var best_count := _visible_count(_camera, centres)
		for iteration in 24:
			var middle := (lower + upper) * 0.5
			_camera.fov = middle
			var visible := _visible_count(_camera, centres)
			if abs(visible - target) < abs(best_count - target):
				best_count = visible
				best_fov = middle
			if visible < target:
				lower = middle
			else:
				upper = middle
		_camera.fov = best_fov
	_visible_at_calibration = _visible_count(_camera, centres)
	_camera_fov = _camera.fov
	_view_setup_usec = Time.get_ticks_usec() - start_usec
	_screenshot_path = "user://benchmarks/visibility/%s_%d_%s.png" % [get_id(), get_unit_count(), _view]
	if DisplayServer.get_name() != "headless" and not _screenshot_queued:
		_screenshot_queued = true
		RenderingServer.frame_post_draw.connect(_save_screenshot, CONNECT_ONE_SHOT)


func _unit_centres() -> Array[Vector3]:
	var points: Array[Vector3] = []
	if _inner == null or _inner._world == null:
		return points
	if _path_kind == "crowd":
		for unit: Node3D in _inner._world.units:
			points.append(unit.global_position + Vector3(0.0, 0.5, 0.0))
		return points
	var world: SimulationDemoWorld = _inner._world
	var snapshot: SimulationSnapshot = world.sim.get_snapshot()
	var positions: PackedVector2Array = snapshot.get_positions()
	var heights: PackedFloat32Array = snapshot.get_heights()
	for index in positions.size():
		# SimulationDemoWorld is a plain Node: snapshot positions are already in world space (x, z).
		points.append(Vector3(positions[index].x, heights[index] + 0.5, positions[index].y))
	return points


func _visible_count(camera: Camera3D, points: Array[Vector3]) -> int:
	var visible := 0
	var rect := camera.get_viewport().get_visible_rect()
	for point: Vector3 in points:
		if camera.is_position_behind(point):
			continue
		if rect.has_point(camera.unproject_position(point)):
			visible += 1
	return visible


func _node_state() -> Dictionary:
	var idle := 0
	var pending := 0
	var ordered_moving := 0
	var moving := 0
	for unit: Node in _inner._world.units:
		var mover: UnitMover = unit.mover
		match mover.state:
			UnitMover.State.IDLE:
				idle += 1
			UnitMover.State.PENDING:
				pending += 1
			UnitMover.State.MOVING:
				ordered_moving += 1
		if mover.velocity.length_squared() > 0.0001:
			moving += 1
	return {"idle_units": idle, "pending_path_units": pending,
		"ordered_moving_units": ordered_moving, "moving_units": moving}


func _simulation_state() -> Dictionary:
	var snapshot: SimulationSnapshot = _inner._world.sim.get_snapshot()
	var velocities: PackedVector2Array = snapshot.get_velocities()
	var moving := 0
	for velocity: Vector2 in velocities:
		if velocity.length_squared() > 0.0001:
			moving += 1
	return {"idle_units": velocities.size() - moving, "pending_path_units": 0,
		"ordered_moving_units": moving, "moving_units": moving}


func _save_screenshot() -> void:
	if _inner == null or _camera == null:
		return
	var absolute := ProjectSettings.globalize_path(_screenshot_path)
	var error := DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	if error != OK:
		_screenshot_error = "cannot create screenshot directory (%d)" % error
		return
	var image := _camera.get_viewport().get_texture().get_image()
	_screenshot_error = error_string(image.save_png(absolute)) if image != null else "viewport image unavailable"
