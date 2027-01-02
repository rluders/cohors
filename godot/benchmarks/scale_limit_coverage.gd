extends SceneTree
## Companion probe for the scale-limit measurements. It replays the same benchmark scenario, seed,
## warm-up and measured tick count, then records per-tick population state outside the timed step. This
## deliberately does not feed those state-scan costs into the benchmark report; use the C-20 report for
## timing and this file for workload-coverage evidence.
##
## Example:
## godot --headless --path godot --script res://benchmarks/scale_limit_coverage.gd -- \
##   --scenario crowd_3d --units 19000 --seed 1 --warmup 30 --frames 2800 --out user://coverage.json

const SCENARIOS := {
	"crowd_2d": "res://benchmarks/scenarios/crowd_2d.gd",
	"crowd_3d": "res://benchmarks/scenarios/crowd_3d.gd",
	"simulation_demo_2d": "res://benchmarks/scenarios/simulation_demo_2d.gd",
	"simulation_demo_3d": "res://benchmarks/scenarios/simulation_demo_3d.gd",
}
const MOVING_SPEED_SQUARED := 0.0001 # MovementProfile.rest_speed (0.01) squared.


func _initialize() -> void:
	_main.call_deferred()


func _main() -> void:
	var args := _parse_args(OS.get_cmdline_user_args())
	if args.has("error"):
		push_error("scale_limit_coverage: " + args.error)
		quit(2)
		return
	var scenario_id: String = args.scenario
	if not SCENARIOS.has(scenario_id):
		push_error("scale_limit_coverage: unsupported scenario '%s'" % scenario_id)
		quit(2)
		return
	var scenario: Object = load(SCENARIOS[scenario_id]).new()
	var options := {"unit_count": int(args.units)}
	if scenario_id.begins_with("crowd_"):
		options["steering"] = String(args.steering)
	var error: String = scenario.configure(options)
	if not error.is_empty():
		push_error("scale_limit_coverage: " + error)
		quit(2)
		return
	var holder := Node.new()
	holder.name = "ScaleLimitCoverage"
	root.add_child(holder)
	error = scenario.setup(holder, int(args.seed))
	if not error.is_empty():
		push_error("scale_limit_coverage: setup failed: " + error)
		scenario.teardown()
		holder.queue_free()
		quit(1)
		return
	await process_frame # Let the scenario's world finish _ready/build.
	for tick in int(args.warmup):
		error = scenario.tick()
		if not error.is_empty():
			break
	if error.is_empty():
		await _capture(scenario, scenario_id, args, holder)
	else:
		push_error("scale_limit_coverage: warm-up tick failed: " + error)
		scenario.teardown()
		holder.queue_free()
		quit(1)


func _capture(scenario: Object, scenario_id: String, args: Dictionary, holder: Node) -> void:
	var samples: Array[Dictionary] = []
	var moving_fractions: Array[float] = []
	var ordered_moving_fractions: Array[float] = []
	var pending_fractions: Array[float] = []
	var full_population_ticks := 0
	var mostly_active_ticks := 0
	var population_accounted_ticks := 0
	var population_mismatch_ticks := 0
	var max_moving := 0
	var min_moving := int(args.units)
	for sample_index in int(args.frames):
		var error: String = scenario.tick()
		if not error.is_empty():
			push_error("scale_limit_coverage: sample tick %d failed: %s" % [sample_index, error])
			scenario.teardown()
			holder.queue_free()
			quit(1)
			return
		var state := _population_state(scenario_id, scenario)
		var moving := int(state.get("nonzero_velocity_units", state.moving_units))
		var ordered_moving := int(state.moving_units)
		var pending := int(state.get("pending_path_units", 0))
		var total := int(args.units)
		var accounted := int(state.moving_units + state.stationary_units) if state.has("stationary_units") else int(state.idle_units + pending + ordered_moving)
		if accounted == total:
			population_accounted_ticks += 1
		else:
			population_mismatch_ticks += 1
		var moving_fraction := float(moving) / maxf(1.0, float(total))
		var pending_fraction := float(pending) / maxf(1.0, float(total))
		moving_fractions.append(moving_fraction)
		ordered_moving_fractions.append(float(ordered_moving) / maxf(1.0, float(total)))
		pending_fractions.append(pending_fraction)
		max_moving = maxi(max_moving, moving)
		min_moving = mini(min_moving, moving)
		if moving == total:
			full_population_ticks += 1
		if moving_fraction >= 0.9 and pending == 0:
			mostly_active_ticks += 1
		state["ordered_moving_units"] = ordered_moving
		state["moving_units"] = moving
		state["accounted_unit_count"] = accounted
		state["sample_index"] = sample_index
		state["world_tick"] = _world_tick(scenario_id, scenario)
		samples.append(state)

	var manifest: Dictionary = scenario.get_manifest()
	var engine_version := Engine.get_version_info()
	var report := {
		"schema": "cohors.scale_limit_coverage",
		"version": 1,
		"created_utc": Time.get_datetime_string_from_system(true) + "Z",
		"git_commit": BenchmarkHarness._git_commit(),
		"engine": {"version": "%s.%s" % [String(engine_version.get("string", "unknown")),
			"mono" if ClassDB.class_exists("CSharpScript") else "standard"], "build": String(engine_version.get("hash", ""))},
		"environment": BenchmarkHarness.environment(),
		"build_configuration": String(args.get("build", "not-recorded")),
		"scenario": scenario_id,
		"unit_count": int(args.units),
		"seed": int(args.seed),
		"warmup_frames": int(args.warmup),
		"measured_frames": int(args.frames),
		"state_sampling": "after each scenario.tick(); outside the timed tick interval",
		"moving_fraction": BenchmarkReport.summarize(moving_fractions),
		"ordered_moving_fraction": BenchmarkReport.summarize(ordered_moving_fractions),
		"pending_fraction": BenchmarkReport.summarize(pending_fractions),
		"min_moving_units": min_moving,
		"max_moving_units": max_moving,
		"all_units_moving_ticks": full_population_ticks,
		"at_least_90pct_moving_no_path_pending_ticks": mostly_active_ticks,
		"population_accounted_ticks": population_accounted_ticks,
		"population_mismatch_ticks": population_mismatch_ticks,
		"manifest": manifest,
		"samples": samples,
	}
	if population_mismatch_ticks > 0:
		push_error("scale_limit_coverage: population accounting mismatch on %d/%d samples" % [population_mismatch_ticks, samples.size()])
		scenario.teardown()
		holder.queue_free()
		quit(1)
		return
	var path: String = String(args.out)
	if path.is_empty():
		path = "user://benchmarks/scale_limit_coverage/%s_%d.json" % [scenario_id, int(args.units)]
	var absolute := ProjectSettings.globalize_path(path)
	var parent := absolute.get_base_dir()
	if DirAccess.make_dir_recursive_absolute(parent) != OK:
		push_error("scale_limit_coverage: cannot create output directory %s" % parent)
		scenario.teardown()
		holder.queue_free()
		quit(1)
		return
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("scale_limit_coverage: cannot write %s" % path)
		scenario.teardown()
		holder.queue_free()
		quit(1)
		return
	file.store_string(JSON.stringify(report, "  ", false) + "\n")
	file.close()
	print("scale_limit_coverage: %s units=%d moving_fraction=%0.3f..%0.3f full_population_ticks=%d/%d -> %s" % [
		scenario_id, int(args.units), report.moving_fraction.p50, report.moving_fraction.p95,
		full_population_ticks, int(args.frames), path])
	scenario.teardown()
	holder.queue_free()
	await process_frame
	quit(0)


func _population_state(scenario_id: String, scenario: Object) -> Dictionary:
	if scenario_id.begins_with("crowd_"):
		var crowd: CrowdWorld = scenario._world
		var idle := 0
		var pending := 0
		var moving := 0
		var velocity_moving := 0
		for unit: Node in crowd.units:
			var mover: UnitMover = unit.mover
			match mover.state:
				UnitMover.State.IDLE:
					idle += 1
				UnitMover.State.PENDING:
					pending += 1
				UnitMover.State.MOVING:
					moving += 1
			if mover.velocity.length_squared() > MOVING_SPEED_SQUARED:
				velocity_moving += 1
		return {"idle_units": idle, "pending_path_units": pending, "moving_units": moving,
			"nonzero_velocity_units": velocity_moving}

	var demo: SimulationDemoWorld = scenario._world
	var snapshot: SimulationSnapshot = demo.sim.get_snapshot()
	var velocities: PackedVector2Array = snapshot.get_velocities()
	var moving_units := 0
	for velocity: Vector2 in velocities:
		if velocity.length_squared() > MOVING_SPEED_SQUARED:
			moving_units += 1
	return {"moving_units": moving_units, "stationary_units": velocities.size() - moving_units}


func _world_tick(scenario_id: String, scenario: Object) -> int:
	if scenario_id.begins_with("crowd_"):
		return scenario._world.total_ticks
	return scenario._world.total_ticks


func _parse_args(user_args: PackedStringArray) -> Dictionary:
	var result := {"scenario": "", "units": "0", "seed": "1", "warmup": "30", "frames": "300", "steering": "native", "out": "", "build": "not-recorded"}
	var index := 0
	while index < user_args.size():
		var key := user_args[index].trim_prefix("--")
		if not result.has(key) or index + 1 >= user_args.size():
			return {"error": "unknown or incomplete argument '%s'" % user_args[index]}
		result[key] = user_args[index + 1]
		index += 2
	for key in ["units", "seed", "warmup", "frames"]:
		if not String(result[key]).is_valid_int():
			return {"error": "--%s must be an integer" % key}
	return result
