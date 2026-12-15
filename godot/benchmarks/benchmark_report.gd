class_name BenchmarkReport
extends RefCounted
## BenchmarkReport (C-20, M0-05): the versioned JSON report, its validator, and its Markdown renderer.
## The schema is documented in docs/benchmarks.md and benchmarks/benchmark_report.schema.json.
## Changes are additive: new optional fields keep schema_version; removing or retyping a field bumps it.

const SCHEMA_ID := "cohors.benchmark_report"
const SCHEMA_VERSION := 1

## Required top-level fields and their JSON types.
const REQUIRED_FIELDS := {
	"schema": TYPE_STRING,
	"schema_version": TYPE_FLOAT,
	"status": TYPE_STRING,
	"error": TYPE_STRING,
	"created_utc": TYPE_STRING,
	"engine": TYPE_DICTIONARY,
	"git_commit": TYPE_STRING,
	"scenario": TYPE_DICTIONARY,
	"seed": TYPE_FLOAT,
	"warmup_frames": TYPE_FLOAT,
	"measured_frames": TYPE_FLOAT,
	"runs": TYPE_FLOAT,
	"frame_ms": TYPE_DICTIONARY,
	"tick_ms": TYPE_DICTIONARY,
	"systems": TYPE_DICTIONARY,
	"memory": TYPE_DICTIONARY,
	"notes": TYPE_ARRAY,
}
const STATUSES: Array[String] = ["ok", "failed"]
const PERCENTILE_FIELDS: Array[String] = ["p50", "p95", "p99", "samples"]


## Nearest-rank percentile of already sorted samples; 0.0 when there are none.
static func percentile(sorted_samples: Array, p: float) -> float:
	if sorted_samples.is_empty():
		return 0.0
	var rank := int(ceil(p / 100.0 * sorted_samples.size()))
	return float(sorted_samples[clampi(rank - 1, 0, sorted_samples.size() - 1)])


static func summarize(samples_ms: Array) -> Dictionary:
	var sorted := samples_ms.duplicate()
	sorted.sort()
	return {
		"p50": percentile(sorted, 50.0),
		"p95": percentile(sorted, 95.0),
		"p99": percentile(sorted, 99.0),
		"max": float(sorted[-1]) if not sorted.is_empty() else 0.0,
		"samples": sorted.size(),
	}


## Returns every schema violation; empty means the report is valid. Works on parsed JSON, where
## numbers are floats.
static func validate(report: Variant) -> PackedStringArray:
	var errors: PackedStringArray = []
	if typeof(report) != TYPE_DICTIONARY:
		return PackedStringArray(["report is not a JSON object"])
	for field: String in REQUIRED_FIELDS:
		if not report.has(field):
			errors.append("missing field '%s'" % field)
		elif typeof(report[field]) != REQUIRED_FIELDS[field]:
			errors.append("field '%s' has type %s, expected %s" % [
				field, type_string(typeof(report[field])), type_string(REQUIRED_FIELDS[field])])
	if not errors.is_empty():
		return errors
	if report["schema"] != SCHEMA_ID:
		errors.append("schema is '%s', expected '%s'" % [report["schema"], SCHEMA_ID])
	if int(report["schema_version"]) != SCHEMA_VERSION:
		errors.append("schema_version %s is not %d" % [report["schema_version"], SCHEMA_VERSION])
	if not report["status"] in STATUSES:
		errors.append("status '%s' is not one of %s" % [report["status"], STATUSES])
	for key: String in ["version", "build"]:
		if typeof(report["engine"].get(key)) != TYPE_STRING:
			errors.append("engine.%s must be a string" % key)
	for key: String in ["id", "dimension"]:
		if typeof(report["scenario"].get(key)) != TYPE_STRING:
			errors.append("scenario.%s must be a string" % key)
	if typeof(report["scenario"].get("unit_count")) != TYPE_FLOAT:
		errors.append("scenario.unit_count must be a number")
	for timing: String in ["frame_ms", "tick_ms"]:
		errors.append_array(_validate_percentiles(report[timing], timing))
	for system: String in report["systems"]:
		errors.append_array(_validate_percentiles(report["systems"][system], "systems.%s" % system))
	for key: String in ["static_bytes", "static_peak_bytes"]:
		if typeof(report["memory"].get(key)) != TYPE_FLOAT:
			errors.append("memory.%s must be a number" % key)
	return errors


static func _validate_percentiles(value: Variant, path: String) -> PackedStringArray:
	var errors: PackedStringArray = []
	if typeof(value) != TYPE_DICTIONARY:
		return PackedStringArray(["%s must be an object" % path])
	for key in PERCENTILE_FIELDS:
		if typeof(value.get(key)) != TYPE_FLOAT:
			errors.append("%s.%s must be a number" % [path, key])
	return errors


## Renders the report as Markdown with no external tooling.
static func to_markdown(report: Dictionary) -> String:
	var lines: PackedStringArray = []
	var scenario: Dictionary = report.get("scenario", {})
	lines.append("# Benchmark: %s" % scenario.get("id", "?"))
	lines.append("")
	lines.append("| Field | Value |")
	lines.append("|---|---|")
	lines.append("| Status | %s%s |" % [report.get("status", "?"),
		"" if String(report.get("error", "")).is_empty() else " — " + String(report["error"])])
	lines.append("| Dimension | %s |" % scenario.get("dimension", "?"))
	lines.append("| Units | %d |" % int(scenario.get("unit_count", 0)))
	lines.append("| Seed | %d |" % int(report.get("seed", 0)))
	lines.append("| Warm-up / measured frames × runs | %d / %d × %d |" % [
		int(report.get("warmup_frames", 0)), int(report.get("measured_frames", 0)), int(report.get("runs", 0))])
	lines.append("| Engine | %s (%s) |" % [report.get("engine", {}).get("version", "?"), report.get("engine", {}).get("build", "?")])
	lines.append("| Commit | `%s` |" % report.get("git_commit", "?"))
	lines.append("| Created (UTC) | %s |" % report.get("created_utc", "?"))
	lines.append("| Memory static / peak | %s / %s |" % [
		String.humanize_size(int(report.get("memory", {}).get("static_bytes", 0))),
		String.humanize_size(int(report.get("memory", {}).get("static_peak_bytes", 0)))])
	lines.append("")
	lines.append("Frame and simulation tick timings are measured separately and never summed.")
	lines.append("")
	lines.append("| Timing (ms) | p50 | p95 | p99 | samples |")
	lines.append("|---|---:|---:|---:|---:|")
	lines.append(_timing_row("Frame", report.get("frame_ms", {})))
	lines.append(_timing_row("Simulation tick", report.get("tick_ms", {})))
	var systems: Dictionary = report.get("systems", {})
	for system: String in systems:
		lines.append(_timing_row("System: " + system, systems[system]))
	var notes: Array = report.get("notes", [])
	if not notes.is_empty():
		lines.append("")
		lines.append("## Notes")
		lines.append("")
		for note in notes:
			lines.append("- %s" % note)
	return "\n".join(lines) + "\n"


static func _timing_row(label: String, timing: Dictionary) -> String:
	return "| %s | %.3f | %.3f | %.3f | %d |" % [
		label, float(timing.get("p50", 0.0)), float(timing.get("p95", 0.0)),
		float(timing.get("p99", 0.0)), int(timing.get("samples", 0))]
