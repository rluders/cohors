extends GdUnitTestSuite
## #441: RequirementModule is a C# global class, so GDScript creates it by name and types variables with
## it, without loading the .cs file by path.


func test_requirement_module_is_created_by_name() -> void:
	var requirements: RequirementModule = RequirementModule.new()
	assert_bool(requirements.define("barracks_unit", {"type": "all", "children": [
		{"type": "unlocked", "key": "barracks"},
		{"type": "integer_at_least", "key": "wood", "value": 50}]})).is_true()
	assert_bool(requirements.has("barracks_unit")).is_true()
	var passed: Dictionary = requirements.check("barracks_unit", {"values": {"wood": 60}, "unlocked": ["barracks"]})
	assert_bool(passed["passed"]).is_true()
	var failed: Dictionary = requirements.explain("barracks_unit", {"values": {"wood": 20}, "unlocked": []})
	assert_bool(failed["passed"]).is_false()
	assert_int((failed["failures"] as Array).size()).is_equal(2)


func test_requirement_module_is_listed_as_a_global_class() -> void:
	var names := ProjectSettings.get_global_class_list().map(func(entry: Dictionary) -> StringName: return entry["class"])
	assert_array(names).contains([&"RequirementModule"])
