extends GdUnitTestSuite
## M2-08: GDScript reaches the C++ adapter (CohorsNative), which calls rts_core. The extension is
## built by native/ (see docs/native/README.md) and is absent from a checkout that has not built it:
## then these cases pass as skipped, unless COHORS_REQUIRE_NATIVE=1 (CI), which makes absence fail.

const CLASS := &"CohorsNative"


func _native_available() -> bool:
	if ClassDB.class_exists(CLASS):
		return true
	assert_bool(OS.get_environment("COHORS_REQUIRE_NATIVE") == "1").override_failure_message(
		"CohorsNative is not loaded; build native/ first (COHORS_REQUIRE_NATIVE=1)").is_false()
	return false


func test_extension_reports_the_core_version() -> void:
	if not _native_available():
		return
	assert_str(ClassDB.class_call_static(CLASS, &"core_version")).is_equal("0.1.0")


func test_batch_checksum_crosses_the_boundary() -> void:
	if not _native_available():
		return
	assert_int(ClassDB.class_call_static(CLASS, &"checksum", PackedInt32Array([0, 5, -1]))).is_equal(7 + 162 - 24)
	assert_int(ClassDB.class_call_static(CLASS, &"checksum", PackedInt32Array())).is_equal(0)
	# Same formula as the C# probe, element by element.
	var probe: Object = load("res://addons/cohors/dotnet/Core/FrameworkInteropProbe.cs").new()
	var values := PackedInt32Array([3, 14, -15, 92])
	var expected := 0
	for value in values:
		expected += probe.ComputeChecksum(value)
	probe.free()
	assert_int(ClassDB.class_call_static(CLASS, &"checksum", values)).is_equal(expected)


func test_extension_is_registered_from_the_addon() -> void:
	if not _native_available():
		return
	assert_bool(FileAccess.file_exists("res://addons/cohors/native/cohors_native.gdextension")).is_true()
	assert_bool(GDExtensionManager.get_loaded_extensions().has("res://addons/cohors/native/cohors_native.gdextension")).is_true()
