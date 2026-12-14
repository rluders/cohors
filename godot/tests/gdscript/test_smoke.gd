extends GdUnitTestSuite
## M0-04 smoke tests: the framework scripts load, and GDScript can call the C# interop probe.

const PROBE_SCRIPT := "res://addons/cohors/dotnet/Core/FrameworkInteropProbe.cs"
const FRAMEWORK_SCRIPTS := [
	"res://addons/cohors/core/signals.gd",
	"res://addons/cohors/core/raycaster.gd",
	"res://addons/cohors/entities/base_entity.gd",
	"res://addons/cohors/entities/unit_entity.gd",
]


func test_framework_scripts_load() -> void:
	for path: String in FRAMEWORK_SCRIPTS:
		var script: Script = load(path)
		assert_object(script).override_failure_message("cannot load %s" % path).is_not_null()
		assert_bool(script.can_instantiate()).override_failure_message("cannot instantiate %s" % path).is_true()


func test_interop_probe_is_a_csharp_global_class() -> void:
	var found := ProjectSettings.get_global_class_list().any(
		func(entry: Dictionary) -> bool:
			return entry["class"] == &"FrameworkInteropProbe" and entry["language"] == &"C#"
	)
	assert_bool(found).is_true()


func test_interop_probe_checksum_from_gdscript() -> void:
	var probe: Node = auto_free(load(PROBE_SCRIPT).new())
	assert_int(probe.ComputeChecksum(0)).is_equal(7)
	assert_int(probe.ComputeChecksum(5)).is_equal(162)
	assert_int(probe.ComputeChecksum(-1)).is_equal(-24)
