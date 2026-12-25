extends GdUnitTestSuite
## M0-07: the plugin's registration table is valid, and registering mirrors unregistering.

const PluginTypes := preload("res://addons/cohors/plugin_types.gd")
const PluginTypeRegistrar := preload("res://addons/cohors/plugin_type_registrar.gd")
const PLUGIN_SCRIPT := "res://addons/cohors/plugin.gd"
const SAMPLE_ROW := {
	"name": "CohorsTestType",
	"base": "Node",
	"script": "res://addons/cohors/core/base_manager.gd",
}

var _added: Array[String] = []
var _removed: Array[String] = []


func before_test() -> void:
	_added.clear()
	_removed.clear()


func _record_add(type_name: String, _base: String, _script: Script, _icon: Texture2D) -> void:
	_added.append(type_name)


func _record_remove(type_name: String) -> void:
	_removed.append(type_name)


func test_plugin_script_parses() -> void:
	var script: Script = load(PLUGIN_SCRIPT)
	assert_object(script).is_not_null()
	assert_bool(script.can_instantiate()).is_true()


func test_every_table_row_is_valid() -> void:
	for row: Dictionary in PluginTypes.TYPES:
		assert_str(PluginTypeRegistrar.validate_row(row)).is_empty()


func test_table_names_are_unique() -> void:
	var names: Array = PluginTypes.TYPES.map(func(row: Dictionary) -> String: return row["name"])
	for type_name: String in names:
		assert_int(names.count(type_name)).is_equal(1)


func test_register_and_unregister_mirror_each_other() -> void:
	var registrar := PluginTypeRegistrar.new()
	assert_array(registrar.register_all([SAMPLE_ROW], _record_add)).is_empty()
	registrar.unregister_all(_record_remove)
	assert_array(_added).contains_exactly(["CohorsTestType"])
	assert_array(_removed).contains_exactly(["CohorsTestType"])
	assert_array(registrar.registered_types()).is_empty()


func test_reenable_does_not_register_twice() -> void:
	var registrar := PluginTypeRegistrar.new()
	registrar.register_all([SAMPLE_ROW], _record_add)
	registrar.register_all([SAMPLE_ROW], _record_add)
	assert_array(_added).contains_exactly(["CohorsTestType"])
	registrar.unregister_all(_record_remove)
	registrar.register_all([SAMPLE_ROW], _record_add)
	assert_array(_added).contains_exactly(["CohorsTestType", "CohorsTestType"])
	assert_array(_removed).contains_exactly(["CohorsTestType"])


func test_invalid_rows_are_reported_and_skipped() -> void:
	var registrar := PluginTypeRegistrar.new()
	var bad_base := SAMPLE_ROW.duplicate()
	bad_base["base"] = "NoSuchClass"
	var bad_script := SAMPLE_ROW.duplicate()
	bad_script["script"] = "res://does/not/exist.gd"
	var errors := registrar.register_all([bad_base, bad_script, {"name": "Incomplete"}], _record_add)
	assert_int(errors.size()).is_equal(3)
	assert_array(_added).is_empty()


func test_missing_classes_names_rows_not_in_the_class_cache() -> void:
	assert_array(PluginTypeRegistrar.missing_classes(PluginTypes.TYPES)).is_empty()
	var unknown := SAMPLE_ROW.duplicate()
	unknown["name"] = "CohorsNoSuchClass"
	assert_array(PluginTypeRegistrar.missing_classes([SAMPLE_ROW, unknown])).contains_exactly(["CohorsTestType", "CohorsNoSuchClass"])
