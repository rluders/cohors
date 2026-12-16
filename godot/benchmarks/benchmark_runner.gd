extends SceneTree
## Headless benchmark entry point (M0-05). Runs one scenario and writes report.json and report.md.
##
## godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
##     --scenario smoke_empty_ticks [--out DIR] [--seed N] [--warmup N] [--frames N] [--runs N]
##     [--units N] [--run-index N] [--steering auto|managed|native] [--warmup-ms N] [--measure-ms N]
##     [--scenario-path res://path/to/scenario.gd]
## --scenario loads res://benchmarks/scenarios/<id>.gd. The default output directory is
## user://benchmarks/<id>/. Exit code: 0 when the scenario ran and the report is valid, 1 otherwise,
## 2 for bad arguments.

const SCENARIO_DIR := "res://benchmarks/scenarios/"


func _initialize() -> void:
	_main.call_deferred()


func _main() -> void:
	var args := _parse_args(OS.get_cmdline_user_args())
	if args.has("error"):
		push_error("benchmark_runner: " + args["error"])
		quit(2)
		return
	var path: String = args.get("scenario-path", SCENARIO_DIR + String(args.get("scenario", "")) + ".gd")
	if not ResourceLoader.exists(path):
		push_error("benchmark_runner: scenario script not found: %s" % path)
		quit(2)
		return
	var scenario: Object = load(path).new()
	var options := {}
	if args.has("units"):
		options["unit_count"] = int(args["units"])
	if args.has("run-index"):
		options["run_index"] = int(args["run-index"])
	if args.has("steering"):
		options["steering"] = String(args["steering"])
	if not options.is_empty():
		if not scenario.has_method("configure"):
			push_error("benchmark_runner: scenario does not accept --units, --run-index or --steering")
			quit(2)
			return
		var configure_error: String = scenario.configure(options)
		if not configure_error.is_empty():
			push_error("benchmark_runner: " + configure_error)
			quit(2)
			return

	var harness := BenchmarkHarness.new()
	harness.seed = int(args.get("seed", 0))
	harness.warmup_frames = int(args.get("warmup", harness.warmup_frames))
	harness.measured_frames = int(args.get("frames", harness.measured_frames))
	harness.runs = int(args.get("runs", harness.runs))
	harness.min_warmup_ms = int(args.get("warmup-ms", 0))
	harness.min_measure_ms = int(args.get("measure-ms", 0))
	# With a window, measure uncapped: no vsync, no frame cap (M0.5-02).
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
	else:
		# Headless, the engine sleeps low_processor_usage_mode_sleep_usec (6.9 ms by default) every
		# frame because no window can draw; frame time would measure that sleep, not work.
		OS.low_processor_usage_mode_sleep_usec = 0
	var report: Dictionary = await harness.run(scenario, self)

	var scenario_id: String = report["scenario"]["id"]
	var out_dir: String = args.get("out", "user://benchmarks/%s" % scenario_id)
	var write_error := _write_report(report, out_dir)
	# Validate the JSON exactly as written, not the in-memory dictionary.
	var parsed: Variant = JSON.parse_string(JSON.stringify(report))
	var violations := BenchmarkReport.validate(parsed)
	for violation in violations:
		push_error("benchmark_runner: report schema: " + violation)
	print("benchmark_runner: %s %s -> %s" % [scenario_id, report["status"], ProjectSettings.globalize_path(out_dir)])
	if report["status"] != "ok":
		push_error("benchmark_runner: scenario failed: " + String(report["error"]))
	var ok: bool = report["status"] == "ok" and violations.is_empty() and write_error.is_empty()
	if not write_error.is_empty():
		push_error("benchmark_runner: " + write_error)
	quit(0 if ok else 1)


func _write_report(report: Dictionary, out_dir: String) -> String:
	var absolute := ProjectSettings.globalize_path(out_dir)
	if DirAccess.make_dir_recursive_absolute(absolute) != OK:
		return "cannot create %s" % absolute
	for entry in [["report.json", JSON.stringify(report, "  ", false) + "\n"], ["report.md", BenchmarkReport.to_markdown(report)]]:
		var file := FileAccess.open(absolute.path_join(entry[0]), FileAccess.WRITE)
		if file == null:
			return "cannot write %s" % absolute.path_join(entry[0])
		file.store_string(entry[1])
	return ""


static func _parse_args(user_args: PackedStringArray) -> Dictionary:
	var known := ["scenario", "scenario-path", "out", "seed", "warmup", "frames", "runs", "units", "run-index", "warmup-ms", "measure-ms", "steering"]
	var numeric := ["seed", "warmup", "frames", "runs", "units", "run-index", "warmup-ms", "measure-ms"]
	var result := {}
	var index := 0
	while index < user_args.size():
		var key := user_args[index].trim_prefix("--")
		if not user_args[index].begins_with("--") or not key in known or index + 1 >= user_args.size():
			return {"error": "unknown or incomplete argument '%s'" % user_args[index]}
		var value := user_args[index + 1]
		if key in numeric and not value.is_valid_int():
			return {"error": "--%s needs an integer, got '%s'" % [key, value]}
		result[key] = value
		index += 2
	if not result.has("scenario") and not result.has("scenario-path"):
		return {"error": "pass --scenario <id> or --scenario-path <res://...>"}
	return result
