extends GdUnitTestSuite
## M0-05: benchmark harness, report schema, and Markdown renderer.

const SMOKE_SCENARIO := "res://benchmarks/scenarios/smoke_empty_ticks.gd"
const FAILING_SCENARIO := "res://tests/fixtures/benchmarks/failing_scenario.gd"
const SCHEMA_FILE := "res://benchmarks/benchmark_report.schema.json"


func _harness(frames: int, runs: int = 1) -> BenchmarkHarness:
	var harness := BenchmarkHarness.new()
	harness.warmup_frames = 2
	harness.measured_frames = frames
	harness.runs = runs
	harness.seed = 7
	return harness


func test_smoke_scenario_conforms() -> void:
	var scenario: Object = load(SMOKE_SCENARIO).new()
	assert_array(BenchmarkScenarioContract.missing_methods(scenario)).is_empty()
	assert_array(BenchmarkScenarioContract.DIMENSIONS).contains([scenario.get_dimension()])


func test_percentiles_use_nearest_rank() -> void:
	var samples := range(1, 101).map(func(value: int) -> float: return float(value))
	var summary := BenchmarkReport.summarize(samples)
	assert_float(summary["p50"]).is_equal(50.0)
	assert_float(summary["p95"]).is_equal(95.0)
	assert_float(summary["p99"]).is_equal(99.0)
	assert_int(summary["samples"]).is_equal(100)
	assert_float(BenchmarkReport.summarize([])["p95"]).is_equal(0.0)


func test_smoke_run_produces_a_valid_report() -> void:
	var report: Dictionary = await _harness(10, 2).run(load(SMOKE_SCENARIO).new(), get_tree())
	assert_str(report["status"]).is_equal("ok")
	var parsed: Variant = JSON.parse_string(JSON.stringify(report))
	assert_array(BenchmarkReport.validate(parsed)).is_empty()
	# Frame and tick timings are separate series, each with every measured sample, warm-up discarded.
	assert_int(report["frame_ms"]["samples"]).is_equal(20)
	assert_int(report["tick_ms"]["samples"]).is_equal(20)
	assert_bool(report["frame_ms"] != report["tick_ms"]).is_true()
	assert_int(report["systems"]["checksum_step"]["samples"]).is_equal(20)
	assert_str(report["scenario"]["id"]).is_equal("smoke_empty_ticks")
	assert_int(report["seed"]).is_equal(7)
	assert_str(report["engine"]["version"]).contains("4.8")


func test_failing_scenario_is_reported_as_failed() -> void:
	var report: Dictionary = await _harness(10).run(load(FAILING_SCENARIO).new(), get_tree())
	assert_str(report["status"]).is_equal("failed")
	assert_str(report["error"]).contains("fixture failure on purpose")
	assert_array(BenchmarkReport.validate(JSON.parse_string(JSON.stringify(report)))).is_empty()


func test_non_conforming_scenario_fails() -> void:
	var report: Dictionary = await _harness(5).run(RefCounted.new(), get_tree())
	assert_str(report["status"]).is_equal("failed")
	assert_str(report["error"]).contains("does not implement")


func test_validator_rejects_broken_reports() -> void:
	var report: Dictionary = await _harness(3).run(load(SMOKE_SCENARIO).new(), get_tree())
	var parsed: Dictionary = JSON.parse_string(JSON.stringify(report))
	var missing := parsed.duplicate(true)
	missing.erase("tick_ms")
	assert_array(BenchmarkReport.validate(missing)).contains(["missing field 'tick_ms'"])
	var wrong_status := parsed.duplicate(true)
	wrong_status["status"] = "maybe"
	assert_array(BenchmarkReport.validate(wrong_status)).is_not_empty()
	var bad_percentile := parsed.duplicate(true)
	bad_percentile["frame_ms"].erase("p95")
	assert_array(BenchmarkReport.validate(bad_percentile)).contains(["frame_ms.p95 must be a number"])
	assert_array(BenchmarkReport.validate([])).is_not_empty()


func test_schema_file_matches_the_validator() -> void:
	var schema: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SCHEMA_FILE))
	var required: Array = schema["required"]
	required.sort()
	var expected: Array = BenchmarkReport.REQUIRED_FIELDS.keys()
	expected.sort()
	assert_array(required).is_equal(expected)
	assert_int(int(schema["properties"]["schema_version"]["const"])).is_equal(BenchmarkReport.SCHEMA_VERSION)
	assert_str(schema["properties"]["schema"]["const"]).is_equal(BenchmarkReport.SCHEMA_ID)


func test_markdown_renders_both_timings() -> void:
	var report: Dictionary = await _harness(3).run(load(SMOKE_SCENARIO).new(), get_tree())
	var markdown := BenchmarkReport.to_markdown(report)
	assert_str(markdown).starts_with("# Benchmark: smoke_empty_ticks")
	assert_str(markdown).contains("| Frame |")
	assert_str(markdown).contains("| Simulation tick |")
	assert_str(markdown).contains("never summed")
