extends GdUnitTestSuite
## #395: the "Cohors: Set up project..." plan (what would change), idempotence, and keeping user
## overrides. A fake settings store and a user:// root stand in for a fresh project, so the real
## project.godot is never written.

const Setup := preload("res://addons/cohors/editor/project_setup.gd")
const ROOT := "user://cohors_project_setup_test"
const ProjectSetupModule := preload("res://addons/cohors/editor/modules/project_setup_editor_module.gd")
const ProjectSetupDialog := preload("res://addons/cohors/editor/modules/project_setup_dialog.gd")


## A project.godot in memory: only what was set exists. save() returns `save_error`.
class FakeSettings extends RefCounted:
	var values := {}
	var save_error := OK
	var saves := 0

	func has_setting(key: String) -> bool:
		return values.has(key)

	func get_setting(key: String, default: Variant = null) -> Variant:
		return values.get(key, default)

	func set_setting(key: String, value: Variant) -> void:
		values[key] = value

	func save() -> Error:
		saves += 1
		return save_error


## Writes only the first half of every template and reports the write as failed, like a full disk.
class CutOffSetup extends CohorsProjectSetup:
	func _write(path: String, text: String) -> Error:
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_string(text.left(text.length() / 2))
		file.close()
		return ERR_FILE_CANT_WRITE


class FakePlugin extends RefCounted:
	var menu := {}

	func add_tool_menu_item(item_name: String, callable: Callable) -> void:
		menu[item_name] = callable

	func remove_tool_menu_item(item_name: String) -> void:
		menu.erase(item_name)


var _store: FakeSettings


func before_test() -> void:
	_remove(ProjectSettings.globalize_path(ROOT))
	DirAccess.make_dir_recursive_absolute(ROOT)
	_store = FakeSettings.new()
	_store.values["application/config/name"] = "My Game!"


func after_test() -> void:
	_remove(ProjectSettings.globalize_path(ROOT))


func _setup() -> CohorsProjectSetup:
	var setup := Setup.new()
	setup.store = _store
	setup.root = ROOT
	return setup


func _of(items: Array[Dictionary], kind: Setup.Kind) -> Array[Dictionary]:
	return items.filter(func(item: Dictionary) -> bool: return item["kind"] == kind)


func _item(items: Array[Dictionary], key: String) -> Dictionary:
	for item in items:
		if item["key"] == key:
			return item
	return {}


func _remove(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for dir_name in DirAccess.get_directories_at(path):
		_remove(path.path_join(dir_name))
	for file_name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)


# --- the plan ---

func test_a_fresh_project_plans_every_action_the_settings_folders_and_templates() -> void:
	var items := _setup().plan()
	var inputs := _of(items, Setup.Kind.INPUT)
	assert_int(inputs.size()).is_equal(Setup.default_actions().size())
	assert_bool(inputs.all(func(item: Dictionary) -> bool: return item["status"] == Setup.Status.ADD)).is_true()
	var attack_move := _item(items, "attack_move")
	assert_str(attack_move["note"]).contains("A")
	assert_that(attack_move["current"]).is_null()
	var assembly := _item(items, Setup.ASSEMBLY_NAME)
	assert_int(assembly["status"]).is_equal(Setup.Status.ADD)
	assert_str(assembly["value"]).is_equal("MyGame")
	assert_str(String(assembly["current"])).is_empty()
	var ticks := _item(items, Setup.PHYSICS_TICKS)
	assert_int(ticks["status"]).is_equal(Setup.Status.OK)
	assert_int(ticks["current"]).is_equal(Setup.RECOMMENDED_PHYSICS_TICKS)
	assert_int(_of(items, Setup.Kind.DOTNET)[0]["status"]).is_equal(Setup.Status.MANUAL)
	assert_str(_of(items, Setup.Kind.DOTNET)[0]["note"]).contains("Create C# solution")
	assert_int(_of(items, Setup.Kind.FOLDER).size()).is_equal(Setup.FOLDERS.size())
	assert_int(_of(items, Setup.Kind.TEMPLATE).size()).is_equal(Setup.template_sources().size())
	assert_int(Setup.changes(items).size()).is_equal(inputs.size() + 1 + Setup.FOLDERS.size() + Setup.template_sources().size())
	assert_array(_store.values.keys()).contains_exactly(["application/config/name"])
	assert_array(DirAccess.get_directories_at(ROOT)).is_empty()


func test_folders_and_templates_are_optional() -> void:
	var setup := _setup()
	setup.create_folders = false
	setup.copy_templates = false
	var items := setup.plan()
	assert_array(_of(items, Setup.Kind.FOLDER)).is_empty()
	assert_array(_of(items, Setup.Kind.TEMPLATE)).is_empty()
	setup.apply(items)
	assert_array(DirAccess.get_directories_at(ROOT)).is_empty()


func test_the_default_actions_cover_what_the_managers_read() -> void:
	var actions := Setup.default_actions()
	var command := CommandManager.new()
	for action in [command.queue_action, command.attack_move_action, command.hold_action]:
		assert_bool(actions.has(String(action))).override_failure_message("missing %s" % action).is_true()
	command.free()
	for action in ["select", "command", "zoom_in", "zoom_out", "camera_rotate",
			SelectionManager.CONTROL_GROUP_ACTION % 0, SelectionManager.CONTROL_GROUP_SAVE_ACTION % 9]:
		assert_bool(actions.has(action)).override_failure_message("missing %s" % action).is_true()
	var save_9: InputEventKey = actions[SelectionManager.CONTROL_GROUP_SAVE_ACTION % 9][0]
	assert_bool(save_9.ctrl_pressed).is_true()
	assert_int(save_9.physical_keycode).is_equal(KEY_9)


func test_this_repository_project_is_already_set_up() -> void:
	var setup := Setup.new()
	setup.create_folders = false
	setup.copy_templates = false
	var pending := Setup.changes(setup.plan())
	assert_array(pending.map(func(item: Dictionary) -> String: return Setup.describe(item))).is_empty()


# --- applying, idempotence ---

func test_apply_makes_the_plan_and_a_second_run_changes_nothing() -> void:
	var setup := _setup()
	assert_array(setup.apply(setup.plan())).is_empty()
	var attack_move: Dictionary = _store.values["input/attack_move"]
	assert_float(attack_move["deadzone"]).is_equal(Setup.ACTION_DEADZONE)
	assert_int((attack_move["events"][0] as InputEventKey).physical_keycode).is_equal(KEY_A)
	assert_str(_store.values[Setup.ASSEMBLY_NAME]).is_equal("MyGame")
	assert_bool(_store.values.has(Setup.PHYSICS_TICKS)).is_false()
	for folder in Setup.FOLDERS:
		assert_bool(DirAccess.dir_exists_absolute(ROOT.path_join(folder))).is_true()
	for source in Setup.template_sources():
		var target := ROOT.path_join(Setup.TEMPLATE_TARGET).path_join(source.trim_prefix(Setup.TEMPLATE_SOURCE + "/"))
		assert_str(FileAccess.get_file_as_string(target)).is_equal(FileAccess.get_file_as_string(source))
	var before := _store.values.duplicate(true)
	var second := setup.plan()
	assert_array(Setup.changes(second)).is_empty()
	assert_array(setup.apply(second)).is_empty()
	assert_str(var_to_str(_store.values)).is_equal(var_to_str(before))


func test_user_actions_settings_and_files_are_kept() -> void:
	var own := InputEventKey.new()
	own.physical_keycode = KEY_Q
	_store.values["input/attack_move"] = {"deadzone": 0.2, "events": [own]}
	_store.values["input/my_action"] = {"deadzone": 0.5, "events": []}
	_store.values[Setup.PHYSICS_TICKS] = 30
	_store.values[Setup.ASSEMBLY_NAME] = "Other"
	var template := ROOT.path_join(Setup.TEMPLATE_TARGET).path_join("UnitEntity/cohors_unit.gd")
	DirAccess.make_dir_recursive_absolute(template.get_base_dir())
	var file := FileAccess.open(template, FileAccess.WRITE)
	file.store_string("extends UnitEntity\n# mine\n")
	file.close()
	var setup := _setup()
	var items := setup.plan()
	assert_int(_item(items, "attack_move")["status"]).is_equal(Setup.Status.OK)
	assert_str(_item(items, "attack_move")["current"]).contains("Q")
	assert_int(_item(items, Setup.PHYSICS_TICKS)["status"]).is_equal(Setup.Status.KEEP)
	assert_int(_item(items, Setup.PHYSICS_TICKS)["current"]).is_equal(30)
	assert_str(Setup.describe(_item(items, Setup.PHYSICS_TICKS))).starts_with("keep")
	assert_int(_item(items, Setup.ASSEMBLY_NAME)["status"]).is_equal(Setup.Status.KEEP)
	assert_int(_item(items, template)["status"]).is_equal(Setup.Status.OK)
	setup.apply(items)
	assert_int((_store.values["input/attack_move"]["events"][0] as InputEventKey).physical_keycode).is_equal(KEY_Q)
	assert_float(_store.values["input/attack_move"]["deadzone"]).is_equal(0.2)
	assert_bool(_store.values.has("input/my_action")).is_true()
	assert_int(_store.values[Setup.PHYSICS_TICKS]).is_equal(30)
	assert_str(_store.values[Setup.ASSEMBLY_NAME]).is_equal("Other")
	assert_str(FileAccess.get_file_as_string(template)).contains("# mine")


func test_apply_does_not_overwrite_what_appeared_after_the_plan() -> void:
	var setup := _setup()
	var items := setup.plan()
	_store.values["input/select"] = {"deadzone": 0.5, "events": []}
	_store.values[Setup.ASSEMBLY_NAME] = "Late"
	setup.apply(items)
	assert_array(_store.values["input/select"]["events"]).is_empty()
	assert_str(_store.values[Setup.ASSEMBLY_NAME]).is_equal("Late")


func test_a_template_that_could_not_be_written_fully_is_an_error_and_is_removed() -> void:
	var setup := CutOffSetup.new()
	setup.store = _store
	setup.root = ROOT
	setup.create_folders = false
	var errors := setup.apply(setup.plan())
	var templates := _of(setup.plan(), Setup.Kind.TEMPLATE)
	assert_array(errors).has_size(Setup.template_sources().size())
	assert_str(errors[0]).starts_with("could not write ").contains(error_string(ERR_FILE_CANT_WRITE))
	assert_int(templates.size()).is_equal(Setup.template_sources().size())
	for item in templates:
		assert_bool(FileAccess.file_exists(item["key"])).override_failure_message("%s was left behind" % item["key"]).is_false()
		assert_int(item["status"]).is_equal(Setup.Status.ADD)


func test_an_existing_csproj_names_the_assembly() -> void:
	var file := FileAccess.open(ROOT.path_join("Game.csproj"), FileAccess.WRITE)
	file.store_string("<Project Sdk=\"Godot.NET.Sdk/4.8.0\"></Project>\n")
	file.close()
	var items := _setup().plan()
	assert_str(_item(items, Setup.ASSEMBLY_NAME)["value"]).is_equal("Game")
	var dotnet: Dictionary = _of(items, Setup.Kind.DOTNET)[0]
	assert_int(dotnet["status"]).is_equal(Setup.Status.OK if Setup._dotnet_built() else Setup.Status.MANUAL)


# --- headless checks ---

func test_problems_are_warnings_or_errors_and_vanish_once_set_up() -> void:
	var setup := _setup()
	var warnings := setup.problems()
	assert_bool(CohorsValidation.has_errors(warnings)).is_false()
	assert_array(CohorsValidation.messages(warnings)).contains(["input action 'attack_move' is missing (default A); run Project > Tools > Cohors: Set up project..."])
	assert_bool(CohorsValidation.has_errors(setup.problems(true))).is_true()
	setup.apply(setup.plan())
	var file := FileAccess.open(ROOT.path_join("MyGame.csproj"), FileAccess.WRITE)
	file.store_string("<Project/>\n")
	file.close()
	if Setup._dotnet_built():
		assert_array(setup.problems(true)).is_empty()
	else:
		assert_array(CohorsValidation.messages(setup.problems(true))).has_size(1)


# --- templates ---

func test_every_template_compiles_as_copied() -> void:
	var sources := Setup.template_sources()
	var bases := PackedStringArray()
	for source in sources:
		bases.append(source.get_base_dir().get_file())
		var text := FileAccess.get_file_as_string(source)
		assert_str(text).starts_with("# meta-name: ")
		var script := GDScript.new()
		script.source_code = text
		assert_int(script.reload()).override_failure_message("%s does not compile" % source).is_equal(OK)
		assert_str(script.get_instance_base_type()).is_not_empty()
	for base in ["UnitEntity", "UnitEntity2D", "BuildingEntity", "RefCounted", "EditorModule", "ModuleSpec"]:
		assert_array(bases).contains([base])


## #460: the unit templates' comment says how to make the unit selectable; a unit built that way is.
func test_a_unit_from_the_template_can_be_selected_as_its_comment_says() -> void:
	for source in ["UnitEntity/cohors_unit.gd", "UnitEntity2D/cohors_unit_2d.gd"]:
		var text := FileAccess.get_file_as_string(Setup.TEMPLATE_SOURCE.path_join(source))
		assert_str(text).contains("`Components` child").contains("`root_entity`")
		var script := GDScript.new()
		script.source_code = text
		assert_int(script.reload()).is_equal(OK)
		var world: Node = auto_free(Node.new())
		world.add_child(EntityRegistry.new())
		var selection := SelectionManager.new()
		selection.set_process(false)
		world.add_child(selection)
		var unit: Node = script.new()
		# As the comment says: a Components child, a SelectableComponent under it, root_entity the unit.
		var components := Node.new()
		components.name = "Components"
		unit.add_child(components)
		var selectable := SelectableComponent.new()
		selectable.root_entity = unit
		components.add_child(selectable)
		world.add_child(unit)
		add_child(world)
		selection.select_ids([unit.entity_id] as Array[int])
		assert_array(selection.get_selected_ids()).override_failure_message("%s is not selectable" % source).contains_exactly([unit.entity_id])
		assert_bool(selectable.is_selected).is_true()
		remove_child(world)


func test_the_game_module_template_is_a_valid_module_spec() -> void:
	var script: GDScript = load(Setup.TEMPLATE_SOURCE.path_join("ModuleSpec/cohors_game_module.gd"))
	var spec: ModuleSpec = script.new()
	assert_str(String(spec.id)).is_equal("my_module")
	assert_array(CohorsValidation.validate_module_specs(BuiltinModules.specs() + [spec])).is_empty()


func test_the_editor_module_template_enters_and_exits() -> void:
	var script: GDScript = load(Setup.TEMPLATE_SOURCE.path_join("EditorModule/cohors_editor_module.gd"))
	var module: EditorModule = script.new()
	assert_str(String(module.id())).is_not_empty()


# --- the editor module and the dialog ---

func test_the_editor_module_adds_and_removes_its_tool_menu_item() -> void:
	var plugin := FakePlugin.new()
	var module: EditorModule = ProjectSetupModule.new()
	assert_str(String(module.id())).is_equal("project_setup")
	module.enter(plugin)
	assert_array(plugin.menu.keys()).contains_exactly([ProjectSetupModule.MENU_ITEM])
	module.exit(plugin)
	assert_dict(plugin.menu).is_empty()


func test_the_dialog_lists_the_plan_and_disables_apply_when_nothing_is_left() -> void:
	var dialog: ConfirmationDialog = auto_free(ProjectSetupDialog.new())
	dialog.setup = _setup()
	dialog.refresh_view()
	var text: String = dialog._list.text
	assert_str(text).contains("add  Input action attack_move: A")
	assert_str(text).contains("ok   Setting %s: 60" % Setup.PHYSICS_TICKS)
	assert_str(text).contains("todo C# project")
	assert_bool(dialog.get_ok_button().disabled).is_false()
	dialog.setup.apply(dialog.setup.plan())
	dialog.refresh_view()
	assert_bool(dialog.get_ok_button().disabled).is_true()
	assert_str(dialog._summary.text).contains("Nothing to change")


## #460: a failed save of project.godot leaves Apply available, and the second Apply saves.
func test_the_dialog_offers_apply_again_until_the_settings_are_saved() -> void:
	var dialog: ConfirmationDialog = auto_free(ProjectSetupDialog.new())
	dialog.setup = _setup()
	dialog.setup.create_folders = false
	dialog.setup.copy_templates = false
	_store.save_error = ERR_FILE_CANT_WRITE
	var reports: Array[PackedStringArray] = []
	dialog.applied.connect(func(errors: PackedStringArray) -> void: reports.append(errors))
	dialog.refresh_view()
	dialog._apply()
	assert_int(_store.saves).is_equal(1)
	assert_array(reports[0]).contains(["could not save project.godot: %s" % error_string(ERR_FILE_CANT_WRITE)])
	dialog.refresh_view()
	assert_array(Setup.changes(dialog.setup.plan())).is_empty()
	assert_bool(dialog.get_ok_button().disabled).is_false()
	assert_str(dialog._summary.text).contains("not saved")
	_store.save_error = OK
	dialog._apply()
	assert_int(_store.saves).is_equal(2)
	assert_array(reports[1]).is_empty()
	dialog.refresh_view()
	assert_bool(dialog.get_ok_button().disabled).is_true()
	assert_str(dialog._summary.text).contains("Nothing to change")
