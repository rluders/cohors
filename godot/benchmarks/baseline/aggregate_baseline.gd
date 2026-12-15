extends SceneTree
## Aggregates baseline runs into report.json and report.md (M0.5-02).
##
## godot --headless --path godot --script res://benchmarks/baseline/aggregate_baseline.gd -- \
##     --in DIR --out DIR [--method "text"]
## Reads every DIR/**/report.json; run index 0 (the warm-up run) is skipped. Exit 0 on success, 1 when
## a run failed or nothing was found, 2 for bad arguments.


func _initialize() -> void:
	var args := {}
	var user_args := OS.get_cmdline_user_args()
	for index in range(0, user_args.size() - 1, 2):
		args[user_args[index].trim_prefix("--")] = user_args[index + 1]
	if not args.has("in") or not args.has("out"):
		push_error("aggregate_baseline: pass --in DIR --out DIR")
		quit(2)
		return
	var runs: Array = []
	_collect(String(args["in"]), runs)
	runs = runs.filter(func(run: Dictionary) -> bool: return int(run.get("manifest", {}).get("run_index", 1)) != 0)
	if runs.is_empty():
		push_error("aggregate_baseline: no run reports under %s" % args["in"])
		quit(1)
		return
	var report := BaselineReport.aggregate(runs, {"summary": String(args.get("method", ""))})
	DirAccess.make_dir_recursive_absolute(args["out"])
	var json := FileAccess.open(String(args["out"]).path_join("report.json"), FileAccess.WRITE)
	json.store_string(JSON.stringify(report, "  ", false) + "\n")
	var markdown := FileAccess.open(String(args["out"]).path_join("report.md"), FileAccess.WRITE)
	markdown.store_string(BaselineReport.to_markdown(report))
	print("aggregate_baseline: %d runs, %d results -> %s" % [runs.size(), report["results"].size(), args["out"]])
	quit(0 if report["errors"].is_empty() else 1)


func _collect(dir_path: String, runs: Array) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for file in dir.get_files():
		if file == "report.json":
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir_path.path_join(file)))
			if parsed is Dictionary and parsed.get("schema") == BenchmarkReport.SCHEMA_ID:
				runs.append(parsed)
	var children := Array(dir.get_directories())
	children.sort()
	for child: String in children:
		_collect(dir_path.path_join(child), runs)
