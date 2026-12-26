extends GdUnitTestSuite
## M7-01: editor module registration (C-21), shared validation, the module graph, and the inspector panel.

const EditorModules := preload("res://addons/cohors/editor/editor_modules.gd")
const VALIDATE_PROJECT := "res://addons/cohors/editor/validate_project.gd"

var _entered: Array[String] = []
var _exited: Array[String] = []


class CountingModule extends EditorModule:
	static var entered := 0
	static var exited := 0

	func id() -> StringName:
		return &"counting"

	func enter(_plugin: Object) -> void:
		entered += 1

	func exit(_plugin: Object) -> void:
		exited += 1




func _spec(module_id: StringName, deps: Array[StringName] = []) -> ModuleSpec:
	return ModuleSpec.create(module_id, deps)


func _messages(results: Array[Dictionary]) -> PackedStringArray:
	return CohorsValidation.messages(results)


# --- registration (C-21) ---

func test_every_table_entry_is_an_editor_module_with_a_unique_id() -> void:
	for path in EditorModules.MODULES:
		var module: Variant = (load(path) as Script).new()
		assert_bool(module is EditorModule).is_true()
		assert_str(String((module as EditorModule).id())).is_not_empty()
	assert_array(EditorModuleRegistry.duplicate_ids(EditorModules.MODULES)).is_empty()


func test_entering_twice_registers_once_and_exit_undoes_it() -> void:
	var registry := EditorModuleRegistry.new()
	var module_script: Script = CountingModule
	CountingModule.entered = 0
	CountingModule.exited = 0
	# A script path is how the table names modules; use this suite's inner class through its script.
	assert_array(registry.enter_modules([CountingModule.new()], null)).is_empty()
	assert_array(registry.enter_modules([CountingModule.new()], null)).is_empty()
	assert_int(CountingModule.entered).is_equal(1)
	registry.exit_all(null)
	assert_int(CountingModule.exited).is_equal(1)
	assert_array(registry.entered_ids()).is_empty()
	registry.enter_modules([CountingModule.new()], null)
	assert_int(CountingModule.entered).is_equal(2)
	registry.exit_all(null)
	assert_object(module_script).is_not_null()


func test_a_project_setting_turns_a_module_off() -> void:
	var registry := EditorModuleRegistry.new()
	CountingModule.entered = 0
	ProjectSettings.set_setting("cohors/editor/counting", false)
	registry.enter_modules([CountingModule.new()], null)
	ProjectSettings.set_setting("cohors/editor/counting", null)
	assert_int(CountingModule.entered).is_equal(0)
	assert_array(registry.entered_ids()).is_empty()


func test_invalid_entries_are_reported() -> void:
	var plugin: Object = null
	var registry := EditorModuleRegistry.new()
	var errors := registry.enter_all(["res://nope.gd", "res://addons/cohors/core/base_manager.gd"], plugin)
	assert_int(errors.size()).is_equal(2)


# --- validation ---

func test_builtin_modules_are_clean() -> void:
	assert_array(CohorsValidation.validate_module_specs(BuiltinModules.specs())).is_empty()


func test_missing_dependency_and_cycle_have_the_registry_message() -> void:
	var missing := CohorsValidation.validate_module_specs([_spec(&"combat", [&"command"])])
	assert_array(_messages(missing)).contains_exactly(["module 'combat' depends on missing module 'command'"])
	assert_bool(CohorsValidation.has_errors(missing)).is_true()
	var cycle := CohorsValidation.validate_module_specs([_spec(&"a", [&"b"]), _spec(&"b", [&"a"])])
	assert_array(_messages(cycle)).contains_exactly(["dependency cycle: a -> b -> a"])


func test_disabled_dependency_and_unselected_backend_are_reported() -> void:
	var base := _spec(&"base")
	base.enabled = false
	var user := _spec(&"user", [&"base"])
	user.backends = [&"a", &"b"]
	var results := CohorsValidation.validate_module_specs([base, user])
	assert_array(_messages(results)).contains_exactly([
		"module 'user' is enabled but depends on disabled module 'base'",
		"module 'user' requires a backend (one of [&\"a\", &\"b\"]) but none is selected"])
	user.backend = &"c"
	assert_array(_messages(CohorsValidation.validate_module_specs([base, user]))).contains(
		"module 'user' selects unknown backend 'c'")


func test_navigation_profile_and_movement_profile_warnings_surface() -> void:
	var profile := NavigationProfile.new()
	profile.cell_size = 0.0
	assert_bool(CohorsValidation.has_errors(CohorsValidation.validate_resource(profile))).is_true()
	assert_array(CohorsValidation.validate_resource(NavigationProfile.new())).is_empty()
	assert_array(CohorsValidation.validate_resource(MovementProfile.new())).is_empty()
	var movement := MovementProfile.new()
	movement.separation_radius = -1.0
	assert_bool(CohorsValidation.has_errors(CohorsValidation.validate_resource(movement))).is_true()


func test_formation_layout_warnings_surface_when_dotnet_is_available() -> void:
	var layout := FormationLayout.new()
	layout.spacing = 0.0
	var results := CohorsValidation.validate_resource(layout)
	assert_int(results.size()).is_greater_equal(1)


func test_validation_order_is_deterministic() -> void:
	var specs: Array = [_spec(&"z", [&"q"]), _spec(&"a", [&"p"]), _spec(&"m")]
	assert_array(CohorsValidation.validate_module_specs(specs)).is_equal(CohorsValidation.validate_module_specs(specs.duplicate()))


func test_headless_and_editor_use_the_same_messages() -> void:
	var broken := _spec(&"orbit", [&"nothing"])
	var shared := _messages(CohorsValidation.validate_module_specs([broken]))
	var panel := ResourceWarningsPanel.build(broken)
	var shown: Array[String] = []
	for label: Label in panel.get_children():
		shown.append(label.text)
	panel.free()
	assert_str("\n".join(shown)).contains(shared[0])


func test_validate_paths_reports_unsupported_files() -> void:
	var results := CohorsValidation.validate_paths(["res://icon.svg"])
	assert_bool(CohorsValidation.has_errors(results)).is_true()


# --- module graph ---

func test_graph_rows_show_inputs_outputs_dependencies_and_backends() -> void:
	var rows := ModuleGraphModel.rows(BuiltinModules.specs())
	var command: Dictionary = rows.filter(func(row: Dictionary) -> bool: return row["id"] == &"command")[0]
	assert_array(command["dependencies"]).contains_exactly([&"selection"])
	assert_array(command["inputs"]).contains_exactly([GameEvents.SELECTION_CHANGED])
	assert_array(command["outputs"]).contains(GameEvents.ORDER_ISSUED)
	assert_array(command["backends"]).contains_exactly([BuiltinModules.PROTOTYPE_BACKEND])
	assert_str(String(rows[0]["id"])).is_equal("combat")


func test_graph_text_marks_missing_dependencies() -> void:
	var text := ModuleGraphModel.to_text([_spec(&"combat", [&"command"])])
	assert_str(text).contains("command (missing)")
	assert_str(text).contains("depends on missing module 'command'")


# --- inspector panel ---

func test_panel_says_no_problems_for_a_valid_resource() -> void:
	var panel := ResourceWarningsPanel.build(NavigationProfile.new())
	assert_int(panel.get_child_count()).is_equal(1)
	assert_str((panel.get_child(0) as Label).text).is_equal("Cohors: no problems")
	panel.free()


func test_inspector_handles_exactly_the_supported_resources() -> void:
	for resource: Resource in [ModuleSpec.new(), NavigationProfile.new(), FormationLayout.new(), MovementProfile.new(), Catalog.new(), MapDefinition.new(), MatchSetup.new()]:
		assert_bool(CohorsValidation.is_supported(resource)).is_true()
	assert_bool(CohorsValidation.is_supported(Resource.new())).is_false()


# --- headless command ---

func test_headless_command_exit_codes() -> void:
	var godot := OS.get_executable_path()
	var project := ProjectSettings.globalize_path("res://")
	var bad := "user://bad_spec.tres"
	var spec := _spec(&"orphan", [&"nothing"])
	ResourceSaver.save(spec, bad)
	var output := []
	var failing := OS.execute(godot, ["--headless", "--path", project, "--script", VALIDATE_PROJECT, "--", bad], output)
	assert_int(failing).is_equal(1)
	assert_str("\n".join(output)).contains("depends on missing module 'nothing'")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(bad))
	var good := "user://good_spec.tres"
	ResourceSaver.save(_spec(&"standalone"), good)
	assert_int(OS.execute(godot, ["--headless", "--path", project, "--script", VALIDATE_PROJECT, "--", good], [])).is_equal(0)
	# #395: this project is set up, so the setup checks pass also when they are errors.
	var strict := []
	assert_int(OS.execute(godot, ["--headless", "--path", project, "--script", VALIDATE_PROJECT, "--", "--require-setup", good], strict)).is_equal(0)
	assert_str("\n".join(strict)).not_contains("[setup]")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(good))
