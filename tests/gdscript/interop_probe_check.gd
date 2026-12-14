extends SceneTree
## Headless check that GDScript can create the C# FrameworkInteropProbe and call it (M0-02).
## Run: godot --headless --path . --script res://tests/gdscript/interop_probe_check.gd
## Moves to GdUnit4 in M0-04.

const PROBE_SCRIPT := "res://addons/rts_framework/dotnet/Core/FrameworkInteropProbe.cs"


func _initialize() -> void:
	var failures: PackedStringArray = []

	var registered := false
	for entry in ProjectSettings.get_global_class_list():
		if entry["class"] == &"FrameworkInteropProbe" and entry["language"] == &"C#":
			registered = true
	if not registered:
		failures.append("FrameworkInteropProbe is not registered as a C# global class")

	var script: Script = load(PROBE_SCRIPT)
	if script == null:
		failures.append("cannot load %s" % PROBE_SCRIPT)
	else:
		var probe: Node = script.new()
		if probe == null:
			failures.append("cannot instantiate FrameworkInteropProbe")
		else:
			_expect_equal(failures, probe.ComputeChecksum(0), 7, "ComputeChecksum(0)")
			_expect_equal(failures, probe.ComputeChecksum(5), 162, "ComputeChecksum(5)")
			_expect_equal(failures, probe.ComputeChecksum(-1), -24, "ComputeChecksum(-1)")
			probe.free()

	if failures.is_empty():
		print("interop_probe_check: PASS")
		quit(0)
	else:
		for failure in failures:
			push_error("interop_probe_check: " + failure)
		quit(1)


func _expect_equal(failures: PackedStringArray, actual: Variant, expected: Variant, label: String) -> void:
	if actual != expected:
		failures.append("%s returned %s, expected %s" % [label, actual, expected])
