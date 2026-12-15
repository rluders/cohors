class_name BaselineReport
extends RefCounted
## Baseline report (M0.5-02): aggregates per-run benchmark reports (C-20) of the reference workloads
## into one report with medians across runs, run-to-run agreement, high-water marks, and the dominant
## system per scale. Rendered by to_markdown(); written by aggregate_baseline.gd.

const SCHEMA_ID := "cohors.baseline_report"
const SCHEMA_VERSION := 1
## Runs agree when the spread (max − min) / median of their p50 frame and p50 tick is within this.
const AGREEMENT_TOLERANCE := 0.10
const TIMING_FIELDS: Array[String] = ["p50", "p95", "p99", "max"]
const MEMORY_FIELDS: Array[String] = ["static_bytes", "static_peak_bytes", "rss_bytes", "rss_peak_bytes", "video_bytes", "node_count", "object_count"]
## Systems timed per physics step; the rest are timed per frame.
const TICK_SYSTEMS: Array[String] = ["movement", "navigation_and_physics"]
const FRAME_SYSTEMS: Array[String] = ["render_cpu", "render_gpu"]

## Requested metrics that the reference workloads do not exercise, with the reason.
const NOT_APPLICABLE := {
	"vision": "Not in the reference workload. The legacy VisionManager only processes units in the scene-defined revealed_units group, which reference units do not join; the scene has no fog of war, so measuring it would add a constant unrelated to unit count. Measured from M5 with the grid vision backend.",
	"selection": "Not in the reference workload: selection only runs on player input, and the workload issues no input at run time.",
	"animation": "Not applicable: the reference units have no skeletal animation (M0.5-01 scope); the legacy units have none either.",
	"gc": "Not applicable: the measured addon is GDScript (reference counted, no managed heap). The C# assembly is loaded but runs no code in the workload. Recorded from the first C# tier (M2).",
	"physics": "Measured together with navigation as navigation_and_physics: avoidance callbacks call move_and_slide inside the navigation step, so the two cannot be separated without engine instrumentation. monitors_max_ms.navigation_process bounds the navigation share.",
	"render_headless": "Render times are only recorded with a window; headless runs have no renderer.",
}


static func median(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	var middle := sorted.size() / 2
	if sorted.size() % 2 == 1:
		return float(sorted[middle])
	return (float(sorted[middle - 1]) + float(sorted[middle])) / 2.0


static func spread(values: Array) -> float:
	var center := median(values)
	if values.is_empty() or is_zero_approx(center):
		return 0.0
	return (float(values.max()) - float(values.min())) / center


## Groups run reports by (scenario, unit count) and aggregates each group. Failed runs are an error.
static func aggregate(runs: Array, method: Dictionary) -> Dictionary:
	var groups := {}
	var errors: PackedStringArray = []
	for run: Dictionary in runs:
		if run.get("status") != "ok":
			errors.append("%s: %s" % [run.get("scenario", {}).get("id", "?"), run.get("error", "failed")])
			continue
		var key := "%s|%d" % [run["scenario"]["id"], int(run["scenario"]["unit_count"])]
		if not groups.has(key):
			groups[key] = []
		groups[key].append(run)
	var results: Array = []
	var keys := groups.keys()
	keys.sort_custom(func(a: String, b: String) -> bool:
		var pa := a.split("|")
		var pb := b.split("|")
		return pa[0] < pb[0] if pa[0] != pb[0] else int(pa[1]) < int(pb[1]))
	for key: String in keys:
		results.append(_aggregate_group(groups[key]))
	var first: Dictionary = runs[0] if not runs.is_empty() else {}
	var commits := {}
	for run: Dictionary in runs:
		commits[run.get("git_commit", "unknown")] = true
	return {
		"schema": SCHEMA_ID,
		"schema_version": SCHEMA_VERSION,
		"created_utc": Time.get_datetime_string_from_system(true) + "Z",
		"engine": first.get("engine", {}),
		"git_commit": ", ".join(PackedStringArray(commits.keys())),
		"environment": first.get("environment", {}),
		"method": method,
		"agreement_tolerance": AGREEMENT_TOLERANCE,
		"results": results,
		"not_applicable": NOT_APPLICABLE,
		"errors": Array(errors),
	}


static func _aggregate_group(runs: Array) -> Dictionary:
	var first: Dictionary = runs[0]
	var manifest: Dictionary = first.get("manifest", {})
	var result := {
		"scenario": first["scenario"]["id"],
		"dimension": first["scenario"]["dimension"],
		"workload": manifest.get("workload", ""),
		"units": int(first["scenario"]["unit_count"]),
		"seed": int(first.get("seed", 0)),
		"runs": runs.size(),
		"frame_ms": _median_timing(runs.map(func(run: Dictionary) -> Dictionary: return run["frame_ms"])),
		"tick_ms": _median_timing(runs.map(func(run: Dictionary) -> Dictionary: return run["tick_ms"])),
		"systems": {},
		"monitors_max_ms": {},
		"memory": {},
		"load_ms": median(runs.map(func(run: Dictionary) -> float: return float(run.get("load_ms", 0.0)))),
	}
	var system_names := {}
	for run: Dictionary in runs:
		for system: String in run["systems"]:
			system_names[system] = true
	for system: String in system_names:
		var timings := runs.filter(func(run: Dictionary) -> bool: return run["systems"].has(system)).map(
			func(run: Dictionary) -> Dictionary: return run["systems"][system])
		result["systems"][system] = _median_timing(timings)
	for monitor: String in first.get("monitors_max_ms", {}):
		result["monitors_max_ms"][monitor] = median(runs.map(func(run: Dictionary) -> float: return float(run["monitors_max_ms"].get(monitor, 0.0))))
	for field in MEMORY_FIELDS:
		var values := runs.filter(func(run: Dictionary) -> bool: return run["memory"].has(field)).map(
			func(run: Dictionary) -> float: return float(run["memory"][field]))
		if not values.is_empty():
			result["memory"][field] = median(values)
	var frame_p50 := float(result["frame_ms"]["p50"])
	result["fps"] = {
		"p50": 1000.0 / frame_p50 if frame_p50 > 0.0 else 0.0,
		"low_5pct": 1000.0 / float(result["frame_ms"]["p95"]) if float(result["frame_ms"]["p95"]) > 0.0 else 0.0,
		"low_1pct": 1000.0 / float(result["frame_ms"]["p99"]) if float(result["frame_ms"]["p99"]) > 0.0 else 0.0,
	}
	result["high_water"] = {
		"frame_ms": runs.map(func(run: Dictionary) -> float: return float(run["frame_ms"].get("max", 0.0))).max(),
		"tick_ms": runs.map(func(run: Dictionary) -> float: return float(run["tick_ms"].get("max", 0.0))).max(),
		"render_cpu_ms": float(result["systems"].get("render_cpu", {}).get("max", 0.0)),
		"render_gpu_ms": float(result["systems"].get("render_gpu", {}).get("max", 0.0)),
		"rss_peak_bytes": runs.map(func(run: Dictionary) -> float: return float(run["memory"].get("rss_peak_bytes", 0.0))).max(),
	}
	var frame_spread := spread(runs.map(func(run: Dictionary) -> float: return float(run["frame_ms"]["p50"])))
	var tick_spread := spread(runs.map(func(run: Dictionary) -> float: return float(run["tick_ms"]["p50"])))
	result["agreement"] = {
		"frame_p50_spread": frame_spread,
		"tick_p50_spread": tick_spread,
		"within_tolerance": frame_spread <= AGREEMENT_TOLERANCE and tick_spread <= AGREEMENT_TOLERANCE,
	}
	# Dominant system: the largest p50 cost within one target frame, where one physics step and one
	# rendered frame happen per frame at the 60 Hz target. Uncapped frame rates are not used, because
	# rendering 2,000 frames per second would make any per-frame cost look dominant.
	var cost := {}
	for system: String in result["systems"]:
		cost[system] = float(result["systems"][system]["p50"])
	result["cost_ms_per_target_frame"] = cost
	var dominant := ""
	for system: String in cost:
		if dominant.is_empty() or cost[system] > cost[dominant]:
			dominant = system
	result["dominant_system"] = dominant
	return result


static func _median_timing(timings: Array) -> Dictionary:
	var summary := {}
	for field in TIMING_FIELDS:
		summary[field] = median(timings.map(func(timing: Dictionary) -> float: return float(timing.get(field, 0.0))))
	summary["samples_per_run"] = median(timings.map(func(timing: Dictionary) -> float: return float(timing.get("samples", 0))))
	return summary


static func to_markdown(report: Dictionary) -> String:
	var lines: PackedStringArray = []
	var env: Dictionary = report.get("environment", {})
	var method: Dictionary = report.get("method", {})
	lines.append("# Baseline: reference workloads (M0.5-02)")
	lines.append("")
	lines.append("Generated by `tools/benchmarks/run-baseline.sh`; raw data in `report.json` and `runs/`.")
	lines.append("")
	lines.append("| Field | Value |")
	lines.append("|---|---|")
	lines.append("| Engine | %s (%s) |" % [report.get("engine", {}).get("version", "?"), report.get("engine", {}).get("build", "?")])
	lines.append("| Commit | `%s` |" % report.get("git_commit", "?"))
	lines.append("| Created (UTC) | %s |" % report.get("created_utc", "?"))
	lines.append("| CPU | %s (%d threads) |" % [env.get("cpu", "?"), int(env.get("cpu_threads", 0))])
	lines.append("| GPU / API | %s / %s |" % [env.get("gpu", "?"), env.get("graphics_api", "?")])
	lines.append("| Driver | %s |" % (env.get("driver", "") if not String(env.get("driver", "")).is_empty() else "not reported by the engine (see reference hardware)"))
	lines.append("| RAM | %s |" % String.humanize_size(int(env.get("ram_bytes", 0))))
	lines.append("| OS / display server | %s / %s |" % [env.get("os", "?"), env.get("display_server", "?")])
	lines.append("| Display | %s windowed, vsync off, max_fps %s, screen %.0f Hz |" % [
		"×".join(PackedStringArray(Array(env.get("window", [])).map(func(v: Variant) -> String: return str(int(v))))),
		str(int(env.get("max_fps", 0))), float(env.get("screen_refresh_hz", 0.0))])
	lines.append("| Physics | %d ticks/s |" % int(env.get("physics_ticks_per_second", 0)))
	lines.append("| Method | %s |" % method.get("summary", ""))
	lines.append("")
	lines.append("Frame time is the interval between engine frames; tick time is one physics step (the legacy")
	lines.append("simulation). They are measured separately and never summed. Values are medians of the per-run")
	lines.append("percentiles. FPS lows are 1000 / p95 and 1000 / p99 frame time.")
	var results: Array = report.get("results", [])
	for dimension: String in ["2d", "3d"]:
		var rows := results.filter(func(result: Dictionary) -> bool: return result["dimension"] == dimension)
		if rows.is_empty():
			continue
		lines.append("")
		lines.append("## %s — %s (`%s`)" % [dimension.to_upper(), rows[0]["workload"], rows[0]["scenario"]])
		lines.append("")
		lines.append("| Units | Frame p50 / p95 / p99 (ms) | FPS p50 / 5% low / 1% low | Tick p50 / p95 / p99 (ms) | Load (ms) | Runs agree |")
		lines.append("|---:|---|---|---|---:|---|")
		for row: Dictionary in rows:
			lines.append("| %d | %s | %.0f / %.0f / %.0f | %s | %.0f | %s (frame %.1f %%, tick %.1f %%) |" % [
				row["units"], _triple(row["frame_ms"]), row["fps"]["p50"], row["fps"]["low_5pct"], row["fps"]["low_1pct"],
				_triple(row["tick_ms"]), row["load_ms"], "yes" if row["agreement"]["within_tolerance"] else "**no**",
				row["agreement"]["frame_p50_spread"] * 100.0, row["agreement"]["tick_p50_spread"] * 100.0])
		lines.append("")
		lines.append("| Units | Movement p50 / p95 (ms/step) | Navigation + physics p50 / p95 (ms/step) | Render CPU p50 / p95 (ms/frame) | Render GPU p50 / p95 (ms/frame) | Navigation monitor max (ms) | Dominant |")
		lines.append("|---:|---|---|---|---|---:|---|")
		for row: Dictionary in rows:
			lines.append("| %d | %s | %s | %s | %s | %.2f | %s |" % [row["units"],
				_pair(row["systems"].get("movement", {})), _pair(row["systems"].get("navigation_and_physics", {})),
				_pair(row["systems"].get("render_cpu", {})), _pair(row["systems"].get("render_gpu", {})),
				float(row["monitors_max_ms"].get("navigation_process", 0.0)), row["dominant_system"]])
		lines.append("")
		lines.append("| Units | Static memory | RSS / peak | Video memory | Nodes | Objects | High-water frame / tick / GPU (ms) |")
		lines.append("|---:|---:|---|---:|---:|---:|---|")
		for row: Dictionary in rows:
			var memory: Dictionary = row["memory"]
			lines.append("| %d | %s | %s / %s | %s | %d | %d | %.2f / %.2f / %.2f |" % [row["units"],
				String.humanize_size(int(memory.get("static_bytes", 0))), String.humanize_size(int(memory.get("rss_bytes", 0))),
				String.humanize_size(int(memory.get("rss_peak_bytes", 0))), String.humanize_size(int(memory.get("video_bytes", 0))),
				int(memory.get("node_count", 0)), int(memory.get("object_count", 0)),
				row["high_water"]["frame_ms"], row["high_water"]["tick_ms"], row["high_water"]["render_gpu_ms"]])
	lines.append("")
	lines.append("## Not applicable or combined")
	lines.append("")
	var not_applicable: Dictionary = report.get("not_applicable", {})
	for metric: String in not_applicable:
		lines.append("- **%s** — %s" % [metric, not_applicable[metric]])
	var errors: Array = report.get("errors", [])
	if not errors.is_empty():
		lines.append("")
		lines.append("## Failed runs")
		lines.append("")
		for error in errors:
			lines.append("- %s" % error)
	return "\n".join(lines) + "\n"


static func _triple(timing: Dictionary) -> String:
	return "%.2f / %.2f / %.2f" % [float(timing.get("p50", 0.0)), float(timing.get("p95", 0.0)), float(timing.get("p99", 0.0))]


static func _pair(timing: Dictionary) -> String:
	if timing.is_empty():
		return "n/a"
	return "%.2f / %.2f" % [float(timing.get("p50", 0.0)), float(timing.get("p95", 0.0))]
