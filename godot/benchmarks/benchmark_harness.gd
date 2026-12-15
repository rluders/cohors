class_name BenchmarkHarness
extends RefCounted
## Runs one IBenchmarkScenario (C-20) on real engine frames and builds a BenchmarkReport (M0-05).
##
## Per frame: the harness awaits the next process frame, records the interval since the previous one
## (frame time), then times scenario.tick() (simulation tick time). Warm-up frames are discarded.
## Timings use Time.get_ticks_usec(), which is monotonic.

var warmup_frames := 30
var measured_frames := 300
var runs := 1
var seed := 0
var notes: PackedStringArray = []


## Runs the scenario and returns a report dictionary. Always returns a report; on failure its status
## is "failed" and error says why.
func run(scenario: Object, tree: SceneTree) -> Dictionary:
	var frame_samples: Array = []
	var tick_samples: Array = []
	var system_samples: Dictionary = {}
	var error := ""
	var missing := BenchmarkScenarioContract.missing_methods(scenario)
	if not missing.is_empty():
		error = "scenario does not implement %s" % ", ".join(missing)
	elif not scenario.get_dimension() in BenchmarkScenarioContract.DIMENSIONS:
		error = "scenario dimension '%s' is not one of %s" % [scenario.get_dimension(), BenchmarkScenarioContract.DIMENSIONS]

	for run_index in runs:
		if not error.is_empty():
			break
		var root := Node.new()
		root.name = "BenchmarkRoot"
		tree.root.add_child(root)
		error = scenario.setup(root, seed)
		if error.is_empty():
			error = await _measure(scenario, tree, frame_samples, tick_samples, system_samples)
		scenario.teardown()
		root.queue_free()
		await tree.process_frame

	return _build_report(scenario, error, frame_samples, tick_samples, system_samples)


func _measure(scenario: Object, tree: SceneTree, frame_samples: Array, tick_samples: Array, system_samples: Dictionary) -> String:
	await tree.process_frame
	var previous_frame_usec := Time.get_ticks_usec()
	for frame_index in warmup_frames + measured_frames:
		await tree.process_frame
		var frame_start := Time.get_ticks_usec()
		var frame_usec := frame_start - previous_frame_usec
		previous_frame_usec = frame_start
		var tick_error: String = scenario.tick()
		var tick_usec := Time.get_ticks_usec() - frame_start
		if not tick_error.is_empty():
			return "tick %d failed: %s" % [frame_index, tick_error]
		if frame_index < warmup_frames:
			continue
		frame_samples.append(frame_usec / 1000.0)
		tick_samples.append(tick_usec / 1000.0)
		var timings: Dictionary = scenario.get_system_timings()
		for system: String in timings:
			if not system_samples.has(system):
				system_samples[system] = []
			system_samples[system].append(float(timings[system]) / 1000.0)
	return ""


func _build_report(scenario: Object, error: String, frame_samples: Array, tick_samples: Array, system_samples: Dictionary) -> Dictionary:
	var has_id := scenario != null and scenario.has_method("get_id")
	var systems := {}
	for system: String in system_samples:
		systems[system] = BenchmarkReport.summarize(system_samples[system])
	var version := Engine.get_version_info()
	var report := {
		"schema": BenchmarkReport.SCHEMA_ID,
		"schema_version": BenchmarkReport.SCHEMA_VERSION,
		"status": "ok" if error.is_empty() else "failed",
		"error": error,
		"created_utc": Time.get_datetime_string_from_system(true) + "Z",
		"engine": {
			"version": "%s.%s" % [version["string"], "mono" if ClassDB.class_exists("CSharpScript") else "standard"],
			"build": String(version.get("hash", "")),
		},
		"git_commit": _git_commit(),
		"scenario": {
			"id": scenario.get_id() if has_id else "unknown",
			"dimension": scenario.get_dimension() if scenario != null and scenario.has_method("get_dimension") else "none",
			"unit_count": scenario.get_unit_count() if scenario != null and scenario.has_method("get_unit_count") else 0,
		},
		"seed": seed,
		"warmup_frames": warmup_frames,
		"measured_frames": measured_frames,
		"runs": runs,
		"frame_ms": BenchmarkReport.summarize(frame_samples),
		"tick_ms": BenchmarkReport.summarize(tick_samples),
		"systems": systems,
		"memory": {
			"static_bytes": OS.get_static_memory_usage(),
			"static_peak_bytes": OS.get_static_memory_peak_usage(),
		},
		"notes": Array(notes),
	}
	# Optional, additive (schema_version unchanged): the workload manifest (M0.5-01).
	if scenario != null and scenario.has_method("get_manifest"):
		report["manifest"] = scenario.get_manifest()
	return report


## The commit under test: $GITHUB_SHA in CI, otherwise `git rev-parse HEAD`, otherwise "unknown".
static func _git_commit() -> String:
	var from_env := OS.get_environment("GITHUB_SHA")
	if not from_env.is_empty():
		return from_env
	var output: Array = []
	var project_dir := ProjectSettings.globalize_path("res://")
	if OS.execute("git", ["-C", project_dir, "rev-parse", "HEAD"], output) == 0 and not output.is_empty():
		return String(output[0]).strip_edges()
	return "unknown"
