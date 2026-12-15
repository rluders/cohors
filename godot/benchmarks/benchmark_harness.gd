class_name BenchmarkHarness
extends RefCounted
## Runs one IBenchmarkScenario (C-20) on real engine frames and builds a BenchmarkReport (M0-05).
##
## Per frame: the harness awaits the next process frame, records the interval since the previous one
## (frame time), then times scenario.tick() (simulation tick time). Warm-up frames are discarded.
## Timings use Time.get_ticks_usec(), which is monotonic.
##
## Optional scenario methods (all additive to C-20):
##   drain_tick_samples() -> Array   usec of every simulation step since the last call. For scenarios
##                                   whose simulation runs in engine callbacks (physics steps), these
##                                   replace the timing of tick().
##   get_system_timings() values may be an Array of usec (one sample each) instead of a single value.
##   get_load_ms() -> float          time from setup to a running workload; reported as load_ms.
##   get_manifest() -> Dictionary    copied into the report as manifest.
## The harness also records the environment (hardware, OS, display) and the worst values of the
## engine's per-second time monitors (monitors_max_ms).

## Engine time monitors (seconds, worst value over the last second) sampled during measurement.
const MONITORS := {
	"process": Performance.TIME_PROCESS,
	"physics_process": Performance.TIME_PHYSICS_PROCESS,
	"navigation_process": Performance.TIME_NAVIGATION_PROCESS,
}

var warmup_frames := 30
var measured_frames := 300
var runs := 1
var seed := 0
## Warm-up and measurement also run until at least this much time has passed.
var min_warmup_ms := 0
var min_measure_ms := 0
## A measured frame at least this long in a windowed run means the compositor stopped presenting the
## window (hidden, minimized, other workspace); the run fails instead of recording a bogus baseline.
const PRESENTATION_STALL_USEC := 900000

## Memory sampled at the end of the last measured run, while the workload is still alive.
var _memory_sample := {}
var notes: PackedStringArray = []


## Runs the scenario and returns a report dictionary. Always returns a report; on failure its status
## is "failed" and error says why.
func run(scenario: Object, tree: SceneTree) -> Dictionary:
	var frame_samples: Array = []
	var tick_samples: Array = []
	var system_samples: Dictionary = {}
	var monitors_max := {}
	var load_ms := -1.0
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
			error = await _measure(scenario, tree, frame_samples, tick_samples, system_samples, monitors_max)
			if scenario.has_method("get_load_ms"):
				load_ms = scenario.get_load_ms()
		scenario.teardown()
		root.queue_free()
		await tree.process_frame

	var report := _build_report(scenario, error, frame_samples, tick_samples, system_samples)
	report["monitors_max_ms"] = monitors_max
	if load_ms >= 0.0:
		report["load_ms"] = load_ms
	return report


func _measure(scenario: Object, tree: SceneTree, frame_samples: Array, tick_samples: Array, system_samples: Dictionary, monitors_max: Dictionary) -> String:
	await tree.process_frame
	var previous_frame_usec := Time.get_ticks_usec()
	var engine_ticks := scenario.has_method("drain_tick_samples")
	var phase_start := previous_frame_usec
	var measuring := false
	var frame_index := 0
	var measured := 0
	while true:
		if not measuring and frame_index >= warmup_frames and Time.get_ticks_usec() - phase_start >= min_warmup_ms * 1000:
			measuring = true
			phase_start = Time.get_ticks_usec()
			if engine_ticks:
				scenario.drain_tick_samples()
		if measuring and measured >= measured_frames and Time.get_ticks_usec() - phase_start >= min_measure_ms * 1000:
			break
		frame_index += 1
		await tree.process_frame
		var frame_start := Time.get_ticks_usec()
		var frame_usec := frame_start - previous_frame_usec
		previous_frame_usec = frame_start
		var tick_error: String = scenario.tick()
		var tick_usec := Time.get_ticks_usec() - frame_start
		if not tick_error.is_empty():
			return "tick %d failed: %s" % [frame_index, tick_error]
		var timings: Dictionary = scenario.get_system_timings()
		var steps: Array = scenario.drain_tick_samples() if engine_ticks else [tick_usec]
		if not measuring:
			continue
		if frame_usec >= PRESENTATION_STALL_USEC and DisplayServer.get_name() != "headless":
			return "window presentation stalled for %d ms at measured frame %d: the compositor is throttling a hidden window; keep the benchmark window visible and focused" % [frame_usec / 1000, measured]
		measured += 1
		frame_samples.append(frame_usec / 1000.0)
		for step in steps:
			tick_samples.append(float(step) / 1000.0)
		for system: String in timings:
			if not system_samples.has(system):
				system_samples[system] = []
			var values: Variant = timings[system]
			for value in (values if values is Array else [values]):
				system_samples[system].append(float(value) / 1000.0)
		for monitor: String in MONITORS:
			monitors_max[monitor] = maxf(monitors_max.get(monitor, 0.0), Performance.get_monitor(MONITORS[monitor]) * 1000.0)
	_memory_sample = memory()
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
		"memory": _memory_sample if not _memory_sample.is_empty() else memory(),
		"environment": environment(),
		"notes": Array(notes),
	}
	# Optional, additive (schema_version unchanged): the workload manifest (M0.5-01).
	if scenario != null and scenario.has_method("get_manifest"):
		report["manifest"] = scenario.get_manifest()
	return report


static func memory() -> Dictionary:
	var memory := {
		"static_bytes": OS.get_static_memory_usage(),
		"static_peak_bytes": OS.get_static_memory_peak_usage(),
		"video_bytes": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),
		"node_count": Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		"object_count": Performance.get_monitor(Performance.OBJECT_COUNT),
	}
	# Resident set size and its high-water mark (Linux only; absent elsewhere).
	var status := FileAccess.open("/proc/self/status", FileAccess.READ)
	while status != null and not status.eof_reached():
		var line := status.get_line()
		for entry: Array in [["VmRSS:", "rss_bytes"], ["VmHWM:", "rss_peak_bytes"]]:
			if line.begins_with(entry[0]):
				memory[entry[1]] = int(line.trim_prefix(entry[0]).strip_edges().split(" ")[0]) * 1024
	return memory


## Hardware, OS, and display facts for the report. Values the platform does not expose are "".
static func environment() -> Dictionary:
	var headless := DisplayServer.get_name() == "headless"
	var driver: PackedStringArray = OS.get_video_adapter_driver_info()
	var window := DisplayServer.window_get_size() if not headless else Vector2i.ZERO
	return {
		"cpu": OS.get_processor_name(),
		"cpu_threads": OS.get_processor_count(),
		"ram_bytes": int(OS.get_memory_info().get("physical", 0)),
		"os": "%s %s" % [OS.get_distribution_name(), OS.get_version()],
		"gpu": RenderingServer.get_video_adapter_name(),
		"gpu_vendor": RenderingServer.get_video_adapter_vendor(),
		"graphics_api": "%s %s" % [RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_api_version()],
		"driver": " ".join(driver).strip_edges(),
		"display_server": DisplayServer.get_name(),
		"headless": headless,
		"window": [window.x, window.y],
		"window_mode": DisplayServer.window_get_mode() if not headless else -1,
		"vsync_mode": DisplayServer.window_get_vsync_mode() if not headless else -1,
		"screen_refresh_hz": DisplayServer.screen_get_refresh_rate() if not headless else -1.0,
		"physics_ticks_per_second": Engine.physics_ticks_per_second,
		"max_fps": Engine.max_fps,
	}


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
