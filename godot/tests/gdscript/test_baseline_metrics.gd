extends GdUnitTestSuite
## M0.5-02: engine-step ticks, per-system instrumentation of the reference workload, environment and
## memory facts, and the baseline aggregation.

const ENGINE_TICK_SCENARIO := "res://tests/fixtures/benchmarks/engine_tick_scenario.gd"


func test_engine_step_scenarios_report_their_steps_and_array_timings() -> void:
	var harness := BenchmarkHarness.new()
	harness.warmup_frames = 2
	harness.measured_frames = 5
	var report: Dictionary = await harness.run(load(ENGINE_TICK_SCENARIO).new(), get_tree())
	assert_str(report["status"]).is_equal("ok")
	assert_array(BenchmarkReport.validate(JSON.parse_string(JSON.stringify(report)))).is_empty()
	assert_int(report["frame_ms"]["samples"]).is_equal(5)
	# Two steps per frame replace the timing of tick().
	assert_int(report["tick_ms"]["samples"]).is_equal(10)
	assert_float(report["tick_ms"]["max"]).is_equal(4.0)
	assert_int(report["systems"]["stepwise"]["samples"]).is_equal(10)
	assert_int(report["systems"]["framewise"]["samples"]).is_equal(5)
	assert_float(report["systems"]["framewise"]["p50"]).is_equal(0.5)
	assert_float(report["load_ms"]).is_equal(12.5)
	for monitor: String in BenchmarkHarness.MONITORS:
		assert_bool(report["monitors_max_ms"].has(monitor)).is_true()


func test_minimum_measure_time_extends_the_run() -> void:
	var harness := BenchmarkHarness.new()
	harness.warmup_frames = 0
	harness.measured_frames = 1
	harness.min_measure_ms = 150
	var start := Time.get_ticks_msec()
	var report: Dictionary = await harness.run(load(ENGINE_TICK_SCENARIO).new(), get_tree())
	assert_int(Time.get_ticks_msec() - start).is_greater_equal(150)
	assert_int(report["frame_ms"]["samples"]).is_greater(1)


func test_report_records_environment_and_memory() -> void:
	var environment := BenchmarkHarness.environment()
	for key: String in ["cpu", "cpu_threads", "ram_bytes", "os", "gpu", "graphics_api", "display_server", "headless", "window", "vsync_mode", "physics_ticks_per_second"]:
		assert_bool(environment.has(key)).override_failure_message("environment lacks %s" % key).is_true()
	var memory := BenchmarkHarness.memory()
	for key: String in ["static_bytes", "static_peak_bytes", "video_bytes", "node_count", "object_count"]:
		assert_bool(memory.has(key)).is_true()
	if OS.get_name() == "Linux":
		assert_int(memory["rss_bytes"]).is_greater(0)
		assert_int(memory["rss_peak_bytes"]).is_greater_equal(memory["rss_bytes"])


func test_reference_workload_times_steps_and_movement() -> void:
	var harness := BenchmarkHarness.new()
	harness.warmup_frames = 30
	harness.measured_frames = 30
	var scenario: ReferenceScenario = load("res://benchmarks/scenarios/reference_3d.gd").new()
	scenario.configure({"unit_count": 100})
	var report: Dictionary = await harness.run(scenario, get_tree())
	assert_str(report["status"]).is_equal("ok")
	assert_int(report["tick_ms"]["samples"]).is_greater(0)
	for system: String in ["movement", "navigation_and_physics"]:
		assert_int(report["systems"][system]["samples"]).is_equal(report["tick_ms"]["samples"])
	# Movement and the rest of the step are parts of the step.
	assert_float(report["systems"]["movement"]["p50"]).is_less_equal(report["tick_ms"]["max"])
	assert_float(report["load_ms"]).is_greater(0.0)
	# Headless: no renderer, so no render timings.
	assert_bool(report["systems"].has("render_gpu")).is_false()
	assert_int(report["manifest"]["unit_count"]).is_equal(100)


func _run(units: int, frame_p50: float, tick_p50: float, movement_p50: float, nav_p50: float, render_p50: float, run_index: int) -> Dictionary:
	var timing := func(p50: float) -> Dictionary: return {"p50": p50, "p95": p50 * 2.0, "p99": p50 * 3.0, "max": p50 * 4.0, "samples": 100}
	return {
		"status": "ok", "error": "", "git_commit": "abc", "seed": 1,
		"engine": {"version": "4.8", "build": "x"},
		"environment": {"physics_ticks_per_second": 60, "cpu": "cpu", "window": [1280, 720]},
		"scenario": {"id": "reference_3d", "dimension": "3d", "unit_count": units},
		"manifest": {"workload": "legacy_3d", "run_index": run_index},
		"frame_ms": timing.call(frame_p50), "tick_ms": timing.call(tick_p50),
		"systems": {"movement": timing.call(movement_p50), "navigation_and_physics": timing.call(nav_p50), "render_cpu": timing.call(render_p50)},
		"monitors_max_ms": {"navigation_process": 5.0},
		"memory": {"static_bytes": 100.0, "rss_bytes": 200.0, "rss_peak_bytes": 300.0 + run_index},
		"load_ms": 10.0 * run_index,
	}


func test_baseline_takes_medians_and_checks_agreement() -> void:
	var runs := [
		_run(100, 1.0, 2.0, 0.5, 1.4, 0.2, 1), _run(100, 1.1, 2.0, 0.6, 1.4, 0.2, 2), _run(100, 1.05, 2.1, 0.4, 1.4, 0.2, 3),
		_run(2000, 10.0, 20.0, 3.0, 15.0, 1.0, 1), _run(2000, 14.0, 20.0, 3.0, 15.0, 1.0, 2), _run(2000, 10.0, 20.0, 3.0, 15.0, 1.0, 3),
	]
	var report := BaselineReport.aggregate(runs, {"summary": "test"})
	assert_str(report["schema"]).is_equal(BaselineReport.SCHEMA_ID)
	assert_array(report["results"]).has_size(2)
	var small: Dictionary = report["results"][0]
	assert_int(small["units"]).is_equal(100)
	assert_int(small["runs"]).is_equal(3)
	assert_float(small["frame_ms"]["p50"]).is_equal_approx(1.05, 0.0001)
	assert_float(small["systems"]["movement"]["p50"]).is_equal_approx(0.5, 0.0001)
	assert_float(small["fps"]["p50"]).is_equal_approx(1000.0 / 1.05, 0.001)
	assert_float(small["load_ms"]).is_equal_approx(20.0, 0.0001)
	assert_float(small["high_water"]["rss_peak_bytes"]).is_equal(303.0)
	assert_bool(small["agreement"]["within_tolerance"]).is_true()
	assert_str(small["dominant_system"]).is_equal("navigation_and_physics")
	# 2,000 units: one run is 40 % off on frame p50, so the runs do not agree.
	var large: Dictionary = report["results"][1]
	assert_float(large["agreement"]["frame_p50_spread"]).is_equal_approx(0.4, 0.0001)
	assert_bool(large["agreement"]["within_tolerance"]).is_false()
	var markdown := BaselineReport.to_markdown(report)
	for text: String in ["## 3D — legacy_3d", "| 2000 |", "**no**", "**vision**", "**gc**", "**physics**"]:
		assert_str(markdown).contains(text)


func test_failed_runs_are_reported() -> void:
	var failed := _run(100, 1.0, 1.0, 1.0, 1.0, 1.0, 1)
	failed["status"] = "failed"
	failed["error"] = "boom"
	var report := BaselineReport.aggregate([failed], {})
	assert_array(report["results"]).is_empty()
	assert_array(report["errors"]).contains(["reference_3d: boom"])
