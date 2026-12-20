extends GdUnitTestSuite
## M8-05: the GDScript face of the requirement evaluator, driven by plain Dictionaries.

const RequirementModuleScript := "res://addons/cohors/dotnet/Requirements/RequirementModule.cs"


func _module() -> RefCounted:
	return load(RequirementModuleScript).new()


func _tree() -> Dictionary:
	return {
		"type": "all",
		"children": [
			{"type": "unlocked", "key": "barracks"},
			{"type": "integer_at_least", "key": "wood", "value": 50},
			{"type": "not", "child": {"type": "flag_set", "key": "banned"}},
		],
	}


func test_define_and_check_pass_and_fail_with_reasons() -> void:
	var m := _module()
	assert_bool(m.define("unit", _tree())).is_true()
	assert_bool(m.has("unit")).is_true()
	var ok: Dictionary = m.check("unit", {"revision": 3, "unlocked": ["barracks"], "values": {"wood": 60}})
	assert_bool(ok["passed"]).is_true()
	assert_int(ok["revision"]).is_equal(3)
	var denied: Dictionary = m.explain("unit", {"values": {"wood": 10}, "flags": ["banned"]})
	assert_str(denied["status"]).is_equal("failed")
	var codes: Array = []
	for f in denied["failures"]:
		codes.append("%s:%s" % [f["path"], f["code"]])
	assert_array(codes).is_equal(["/0:not_unlocked", "/1:value_below_threshold", "/2:not_satisfied"])


func test_missing_and_invalid_inputs_are_explicit() -> void:
	var m := _module()
	assert_bool(m.define("", _tree())).is_false()
	assert_bool(m.define("bad", {"type": "not"})).is_false()
	assert_bool(m.define("bad2", {"type": "all", "children": [1]})).is_false()
	assert_bool(m.has("bad")).is_false()
	assert_str(m.check("nope", {})["status"]).is_equal("invalid_definition")
	m.define("u", {"type": "integer_at_least", "key": "wood", "value": 1})
	assert_str(m.check("u", {})["status"]).is_equal("missing_context")
	m.define("x", {"type": "custom_unregistered"})
	assert_str(m.check("x", {})["status"]).is_equal("unsupported_predicate")
