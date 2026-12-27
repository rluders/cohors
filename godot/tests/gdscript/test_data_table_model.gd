extends GdUnitTestSuite
## #411: the Cohors data table (DataTableModel and the "Data" main-screen page): the project scan, the
## columns per type, edits with undo and redo, the save round trip into the same .tres, the
## CohorsValidation problems per row, sorting and filtering, and a cost edit reaching the base-builder demo.

const DataTablePage := preload("res://addons/cohors/editor/modules/data_table_page.gd")
const DATA_TABLE_MODULE := "res://addons/cohors/editor/modules/data_table_editor_module.gd"
const EditorModules := preload("res://addons/cohors/editor/editor_modules.gd")
const ROOT := "user://cohors_data_table_test"
const DEMO_CATALOG := "res://demo/base_builder/base_builder_catalog_2d.tres"
const DEMO_SCENE := "res://demo/base_builder/base_builder_2d.tscn"
const Type := DataTableModel.TableType

var _undo: UndoRedo
## Strong references to the fixtures' C# resources while a test runs.
var _kept: Array[Resource] = []


func before_test() -> void:
	_undo = UndoRedo.new()
	_remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(ROOT.path_join("addons"))
	_write_fixtures()


func after_test() -> void:
	_undo.free()
	_kept.clear()
	_remove_tree(ROOT)


# catalog.tres: footman (unit, a scene with an AttackComponent and a DamageableComponent), archer (needs
# footman and an unknown "age_9"), tower (a building without a scene); entry_extra.tres: a standalone
# upgrade; addons/skipped.tres: an entry the scan skips; building.tres and ability.tres: C# definitions.
func _write_fixtures() -> void:
	var unit := Node2D.new()
	unit.name = "Unit"
	var health := DamageableComponent.new()
	health.name = "Health"
	health.max_health = 150
	health.armor_class = &"heavy"
	unit.add_child(health)
	health.owner = unit
	var attack := AttackComponent.new()
	attack.name = "Attack"
	attack.damage = 25
	attack.attack_range = 6.5
	unit.add_child(attack)
	attack.owner = unit
	var packed := PackedScene.new()
	assert_int(packed.pack(unit)).is_equal(OK)
	unit.free()
	assert_int(ResourceSaver.save(packed, ROOT.path_join("unit.tscn"))).is_equal(OK)
	var unit_scene := load(ROOT.path_join("unit.tscn")) as PackedScene
	# A scene that only instances unit.tscn: its stats come from the instanced scene.
	var wrapper := Node2D.new()
	wrapper.name = "Wrapper"
	var inner := unit_scene.instantiate()
	wrapper.add_child(inner)
	inner.owner = wrapper
	var wrapped := PackedScene.new()
	assert_int(wrapped.pack(wrapper)).is_equal(OK)
	wrapper.free()
	assert_int(ResourceSaver.save(wrapped, ROOT.path_join("wrapped.tscn"))).is_equal(OK)

	var footman := _entry(&"footman", CatalogEntry.Kind.UNIT, {"gold": 40})
	footman.display_name = "Footman"
	footman.scene = unit_scene
	footman.hotkey = KEY_Q
	var archer := _entry(&"archer", CatalogEntry.Kind.UNIT, {"gold": 20, "wood": 10})
	archer.scene = load(ROOT.path_join("wrapped.tscn"))
	archer.requires = [&"footman", &"age_9"]
	archer.time = 7.5
	var tower := _entry(&"tower", CatalogEntry.Kind.BUILDING, {"stone": 100})
	var catalog := Catalog.new()
	catalog.entries = [footman, archer, tower]
	assert_int(ResourceSaver.save(catalog, ROOT.path_join("catalog.tres"))).is_equal(OK)
	assert_int(ResourceSaver.save(_entry(&"extra", CatalogEntry.Kind.UPGRADE, {}), ROOT.path_join("entry_extra.tres"))).is_equal(OK)
	assert_int(ResourceSaver.save(_entry(&"skipped", CatalogEntry.Kind.ORDER, {}), ROOT.path_join("addons/skipped.tres"))).is_equal(OK)

	var building: Resource = (load(DataTableModel.BUILDING_DEFINITION_SCRIPT) as Script).new()
	building.set(&"DefinitionKey", "barracks")
	building.set(&"Size", Vector2(2, 3))
	building.set(&"RequiredWork", 120)
	assert_int(ResourceSaver.save(building, ROOT.path_join("building.tres"))).is_equal(OK)
	var ability: Resource = (load(DataTableModel.ABILITY_DEFINITION_SCRIPT) as Script).new()
	ability.set(&"Id", "heal")
	ability.set(&"TargetRule", 1)
	ability.set(&"TargetLayers", 5)
	ability.set(&"Amount", 30)
	assert_int(ResourceSaver.save(ability, ROOT.path_join("ability.tres"))).is_equal(OK)


func _entry(id: StringName, kind: CatalogEntry.Kind, cost: Dictionary[String, int]) -> CatalogEntry:
	var entry := CatalogEntry.new()
	entry.id = id
	entry.kind = kind
	entry.cost = cost
	return entry


func _model(type := Type.CATALOG_ENTRY) -> DataTableModel:
	var model := DataTableModel.new(type)
	model.scan(ROOT)
	_kept.append_array(model.rows)
	return model


func _row(model: DataTableModel, label: String) -> int:
	for row in model.row_count():
		if model.row_label(row) == label:
			return row
	return -1


func _texts(model: DataTableModel, key: StringName) -> PackedStringArray:
	var texts := PackedStringArray()
	for row in model.row_count():
		texts.append(model.cell_text(row, key))
	return texts


static func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file_name in dir.get_files():
		dir.remove(file_name)
	for subdir in dir.get_directories():
		_remove_tree(path.path_join(subdir))
	DirAccess.remove_absolute(path)


# --- scan ---

func test_scan_finds_every_entry_in_file_order_and_skips_addons() -> void:
	var model := _model()
	assert_array(_texts(model, &"id")).is_equal(PackedStringArray(["footman", "archer", "tower", "extra"]))
	assert_str(model.owner_path(0)).is_equal(ROOT.path_join("catalog.tres"))
	assert_str(model.owner_path(3)).is_equal(ROOT.path_join("entry_extra.tres"))


func test_scan_finds_the_csharp_definitions_by_script_path() -> void:
	var buildings := _model(Type.BUILDING_DEFINITION)
	assert_int(buildings.row_count()).is_equal(1)
	assert_str(buildings.owner_path(0)).is_equal(ROOT.path_join("building.tres"))
	var abilities := _model(Type.ABILITY_DEFINITION)
	assert_int(abilities.row_count()).is_equal(1)
	assert_str(abilities.row_label(0)).is_equal("heal")


# --- columns per type ---

func test_entry_columns_have_one_cost_column_per_resource_type_and_read_only_scene_stats() -> void:
	var model := _model()
	assert_array(model.column_keys()).is_equal([&"id", &"name", &"kind", &"cost:gold", &"cost:stone", &"cost:wood",
		&"time", &"population", &"requires", &"hotkey",
		&"health", &"armor_class", &"damage", &"attack_range", &"attack_cooldown", &"attack_damage_type", &"file"])
	var editable := {}
	for column in model.columns():
		editable[column["key"]] = column["editable"]
	assert_bool(editable[&"cost:gold"]).is_true()
	assert_bool(editable[&"health"]).is_false()
	assert_bool(editable[&"damage"]).is_false()
	assert_bool(editable[&"file"]).is_false()


func test_definition_columns() -> void:
	assert_array(_model(Type.BUILDING_DEFINITION).column_keys()).is_equal([&"key", &"size", &"required_work", &"passive_work", &"file"])
	assert_array(_model(Type.ABILITY_DEFINITION).column_keys()).is_equal([&"id", &"cooldown", &"range", &"target_rule", &"amount", &"damage_type", &"target_layers", &"file"])


func test_cells_show_the_resource_values() -> void:
	var model := _model()
	var footman := _row(model, "footman")
	var archer := _row(model, "archer")
	assert_str(model.cell_text(footman, &"name")).is_equal("Footman")
	assert_str(model.cell_text(footman, &"kind")).is_equal("Unit")
	assert_str(model.cell_text(footman, &"cost:gold")).is_equal("40")
	assert_str(model.cell_text(footman, &"cost:wood")).is_empty()
	assert_str(model.cell_text(footman, &"hotkey")).is_equal("Q")
	assert_str(model.cell_text(archer, &"requires")).is_equal("footman, age_9")
	assert_str(model.cell_text(archer, &"time")).is_equal("7.5")
	assert_str(model.cell_text(_row(model, "tower"), &"kind")).is_equal("Building")
	var building := _model(Type.BUILDING_DEFINITION)
	assert_str(building.cell_text(0, &"size")).is_equal("2 x 3")
	assert_str(building.cell_text(0, &"required_work")).is_equal("120")
	var ability := _model(Type.ABILITY_DEFINITION)
	assert_str(ability.cell_text(0, &"target_rule")).is_equal("Friendly")
	assert_str(ability.cell_text(0, &"target_layers")).is_equal("Ground, Air")
	assert_str(ability.cell_text(0, &"amount")).is_equal("30")


func test_scene_columns_read_the_packed_scene_stats() -> void:
	var model := _model()
	var footman := _row(model, "footman")
	assert_str(model.cell_text(footman, &"health")).is_equal("150")
	assert_str(model.cell_text(footman, &"armor_class")).is_equal("heavy")
	assert_str(model.cell_text(footman, &"damage")).is_equal("25")
	assert_str(model.cell_text(footman, &"attack_range")).is_equal("6.5")
	# Not set in the scene: the component's default.
	assert_str(model.cell_text(footman, &"attack_cooldown")).is_equal("1")
	# Through an instanced scene.
	assert_str(model.cell_text(_row(model, "archer"), &"health")).is_equal("150")
	# No scene: empty.
	assert_str(model.cell_text(_row(model, "tower"), &"health")).is_empty()
	assert_bool(model.set_cell(footman, &"health", "90", _undo)).is_false()
	assert_str(model.last_error).contains("read-only")
	assert_int(_undo.get_history_count()).is_equal(0)


# --- edit and undo ---

func test_a_cost_edit_is_one_undo_action() -> void:
	var model := _model()
	var footman := _row(model, "footman")
	var entry := model.rows[footman] as CatalogEntry
	assert_bool(model.set_cell(footman, &"cost:gold", "55", _undo)).is_true()
	assert_dict(entry.cost).is_equal({"gold": 55})
	assert_int(_undo.get_history_count()).is_equal(1)
	_undo.undo()
	assert_dict(entry.cost).is_equal({"gold": 40})
	_undo.redo()
	assert_dict(entry.cost).is_equal({"gold": 55})
	# A new resource type adds its column; an empty cell removes the type.
	assert_bool(model.set_cell(footman, &"cost:wood", "5", _undo)).is_true()
	assert_dict(entry.cost).is_equal({"gold": 55, "wood": 5})
	assert_bool(model.set_cell(footman, &"cost:gold", "", _undo)).is_true()
	assert_dict(entry.cost).is_equal({"wood": 5})
	_undo.undo()
	_undo.undo()
	_undo.undo()
	assert_dict(entry.cost).is_equal({"gold": 40})


func test_bad_text_and_unchanged_values_make_no_action() -> void:
	var model := _model()
	var footman := _row(model, "footman")
	assert_bool(model.set_cell(footman, &"cost:gold", "lots", _undo)).is_false()
	assert_str(model.last_error).contains("not an amount")
	assert_bool(model.set_cell(footman, &"cost:gold", "-3", _undo)).is_false()
	assert_bool(model.set_cell(footman, &"kind", "dragon", _undo)).is_false()
	assert_str(model.last_error).contains("Unit, Building")
	assert_bool(model.set_cell(footman, &"hotkey", "NotAKey", _undo)).is_false()
	assert_bool(model.set_cell(footman, &"cost:gold", "40", _undo)).is_true()
	assert_int(_undo.get_history_count()).is_equal(0)


func test_every_editable_entry_column_round_trips_through_undo() -> void:
	var model := _model()
	var archer := _row(model, "archer")
	var entry := model.rows[archer] as CatalogEntry
	assert_bool(model.set_cell(archer, &"id", "bowman", _undo)).is_true()
	assert_bool(model.set_cell(archer, &"name", "Bowman", _undo)).is_true()
	assert_bool(model.set_cell(archer, &"kind", "upgrade", _undo)).is_true()
	assert_bool(model.set_cell(archer, &"time", "3.25", _undo)).is_true()
	assert_bool(model.set_cell(archer, &"population", "2", _undo)).is_true()
	assert_bool(model.set_cell(archer, &"requires", "footman, , tower", _undo)).is_true()
	assert_bool(model.set_cell(archer, &"hotkey", "B", _undo)).is_true()
	assert_str(String(entry.id)).is_equal("bowman")
	assert_str(entry.display_name).is_equal("Bowman")
	assert_int(entry.kind).is_equal(CatalogEntry.Kind.UPGRADE)
	assert_float(entry.time).is_equal(3.25)
	assert_int(entry.population).is_equal(2)
	assert_array(entry.requires).is_equal([&"footman", &"tower"])
	assert_int(entry.hotkey).is_equal(KEY_B)
	for i in 7:
		_undo.undo()
	assert_str(String(entry.id)).is_equal("archer")
	assert_int(entry.kind).is_equal(CatalogEntry.Kind.UNIT)
	assert_float(entry.time).is_equal(7.5)
	assert_array(entry.requires).is_equal([&"footman", &"age_9"])
	assert_int(entry.hotkey).is_equal(KEY_NONE)


func test_csharp_definitions_are_edited_through_set_with_undo() -> void:
	var buildings := _model(Type.BUILDING_DEFINITION)
	var building := buildings.rows[0]
	assert_bool(buildings.set_cell(0, &"size", "4 x 1.5", _undo)).is_true()
	assert_bool(buildings.set_cell(0, &"required_work", "300", _undo)).is_true()
	assert_bool(buildings.set_cell(0, &"size", "big", _undo)).is_false()
	assert_that(building.get(&"Size")).is_equal(Vector2(4, 1.5))
	assert_int(building.get(&"RequiredWork")).is_equal(300)
	var abilities := _model(Type.ABILITY_DEFINITION)
	var ability := abilities.rows[0]
	assert_bool(abilities.set_cell(0, &"target_rule", "any", _undo)).is_true()
	assert_bool(abilities.set_cell(0, &"target_layers", "water, structure", _undo)).is_true()
	assert_bool(abilities.set_cell(0, &"cooldown", "2.5", _undo)).is_true()
	assert_int(ability.get(&"TargetRule")).is_equal(2)
	assert_int(ability.get(&"TargetLayers")).is_equal(10)
	assert_str(abilities.cell_text(0, &"target_layers")).is_equal("Water, Structure")
	assert_bool(abilities.set_cell(0, &"target_layers", "all", _undo)).is_true()
	assert_str(abilities.cell_text(0, &"target_layers")).is_equal("all")
	for i in 6:
		_undo.undo()
	assert_that(building.get(&"Size")).is_equal(Vector2(2, 3))
	assert_int(building.get(&"RequiredWork")).is_equal(120)
	assert_int(ability.get(&"TargetRule")).is_equal(1)
	assert_int(ability.get(&"TargetLayers")).is_equal(5)


# --- save round trip ---

func test_an_edit_saved_with_its_file_reloads_from_the_same_tres() -> void:
	var model := _model()
	var footman := _row(model, "footman")
	assert_bool(model.set_cell(footman, &"cost:gold", "65", _undo)).is_true()
	assert_bool(model.set_cell(footman, &"requires", "tower", _undo)).is_true()
	var path := model.owner_path(footman)
	# The model never writes: the file still has the old cost until the owner is saved.
	assert_dict((ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as Catalog).get_entry(&"footman").cost).is_equal({"gold": 40})
	assert_int(ResourceSaver.save(load(path))).is_equal(OK)
	var reloaded := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as Catalog
	assert_object(reloaded).is_not_null()
	assert_int(reloaded.entries.size()).is_equal(3)
	assert_dict(reloaded.get_entry(&"footman").cost).is_equal({"gold": 65})
	assert_array(reloaded.get_entry(&"footman").requires).is_equal([&"tower"])
	assert_dict(reloaded.get_entry(&"archer").cost).is_equal({"gold": 20, "wood": 10})
	# Still one Catalog file with its entries inside: no second data format.
	var text := FileAccess.get_file_as_string(path)
	assert_str(text).contains("script_class=\"Catalog\"")
	assert_bool(FileAccess.file_exists(path.get_base_dir().path_join("footman.tres"))).is_false()


func test_a_csharp_definition_saves_into_its_tres() -> void:
	var model := _model(Type.ABILITY_DEFINITION)
	assert_bool(model.set_cell(0, &"range", "12", _undo)).is_true()
	assert_int(ResourceSaver.save(load(model.owner_path(0)))).is_equal(OK)
	var reloaded := ResourceLoader.load(model.owner_path(0), "", ResourceLoader.CACHE_MODE_IGNORE)
	_kept.append(reloaded)
	assert_float(reloaded.get(&"Range")).is_equal(12.0)


# --- validation per row ---

func test_catalog_problems_are_shown_on_their_entry_rows() -> void:
	var model := _model()
	assert_array(model.problems(_row(model, "footman"))).is_empty()
	var archer := CohorsValidation.messages(model.problems(_row(model, "archer")))
	assert_array(archer).is_equal(PackedStringArray(["'archer' requires unknown id 'age_9'"]))
	var tower := model.problems(_row(model, "tower"))
	assert_int(tower.size()).is_equal(1)
	assert_str(tower[0]["message"]).is_equal("'tower' is a building without a scene")
	assert_str(tower[0]["source"]).is_equal(ROOT.path_join("catalog.tres"))
	assert_int(tower[0]["severity"]).is_equal(ModuleRegistry.Severity.ERROR)
	assert_array(model.problems(_row(model, "extra"))).is_empty()
	# The rows hold every problem CohorsValidation reports for the catalog, and follow edits.
	var catalog := load(ROOT.path_join("catalog.tres")) as Catalog
	assert_int(CohorsValidation.validate_resource(catalog).size()).is_equal(2)
	assert_bool(model.set_cell(_row(model, "tower"), &"kind", "Upgrade", _undo)).is_true()
	assert_array(model.problems(_row(model, "tower"))).is_empty()


func test_entry_warnings_split_get_warnings_by_entry() -> void:
	var a := _entry(&"a", CatalogEntry.Kind.UPGRADE, {})
	a.requires = [&"b"]
	var b := _entry(&"b", CatalogEntry.Kind.UPGRADE, {})
	b.requires = [&"a"]
	var duplicate := _entry(&"a", CatalogEntry.Kind.ORDER, {})
	var catalog := Catalog.new()
	catalog.entries = [a, b, duplicate, null]
	var joined := PackedStringArray()
	for i in catalog.entries.size():
		joined.append_array(catalog.get_entry_warnings(i))
	assert_array(catalog.get_entry_warnings(0)).is_equal(PackedStringArray(["requires cycle: a -> b -> a"]))
	assert_array(catalog.get_entry_warnings(2)).contains(["duplicate id 'a' (entries 0 and 2)"])
	assert_array(catalog.get_entry_warnings(3)).is_equal(PackedStringArray(["entry 3 is empty"]))
	for warning in catalog.get_warnings():
		assert_array(joined).contains([warning])


# --- sort and filter ---

func test_sort_by_column_and_filter_by_text_and_kind() -> void:
	var model := _model()
	var ids := func(view: PackedInt32Array) -> PackedStringArray:
		var list := PackedStringArray()
		for row in view:
			list.append(model.row_label(row))
		return list
	# Empty costs sort first; ties keep scan order.
	assert_array(ids.call(model.view("", -1, &"cost:gold"))).is_equal(PackedStringArray(["tower", "extra", "archer", "footman"]))
	assert_array(ids.call(model.view("", -1, &"cost:gold", false))).is_equal(PackedStringArray(["footman", "archer", "tower", "extra"]))
	assert_array(ids.call(model.view("", -1, &"id"))).is_equal(PackedStringArray(["archer", "extra", "footman", "tower"]))
	assert_array(ids.call(model.view("FOOT"))).is_equal(PackedStringArray(["footman", "archer"]))
	assert_array(ids.call(model.view("", CatalogEntry.Kind.UNIT))).is_equal(PackedStringArray(["footman", "archer"]))
	assert_array(ids.call(model.view("entry_extra"))).is_equal(PackedStringArray(["extra"]))


func test_undoing_the_last_cost_of_a_type_brings_its_column_back() -> void:
	var model := _model()
	assert_bool(model.set_cell(_row(model, "tower"), &"cost:stone", "", _undo)).is_true()
	assert_array(model.column_keys()).not_contains([&"cost:stone"])
	_undo.undo()
	model.refresh()
	assert_array(model.column_keys()).contains([&"cost:stone"])
	assert_str(model.cell_text(_row(model, "tower"), &"cost:stone")).is_equal("100")


# --- the File column ---

func test_the_file_column_tells_rows_of_different_files_apart() -> void:
	# The same id in a second catalog, and an external entry listed by a catalog in another file.
	var linked := _entry(&"linked", CatalogEntry.Kind.UPGRADE, {})
	assert_int(ResourceSaver.save(linked, ROOT.path_join("linked_entry.tres"))).is_equal(OK)
	var other := Catalog.new()
	other.entries = [_entry(&"footman", CatalogEntry.Kind.ORDER, {}), load(ROOT.path_join("linked_entry.tres"))]
	assert_int(ResourceSaver.save(other, ROOT.path_join("other_catalog.tres"))).is_equal(OK)
	var model := _model()
	var files := {}
	for row in model.row_count():
		files[model.row_label(row) + "@" + model.cell_text(row, &"file")] = true
	assert_dict(files).contains_keys(["footman@catalog.tres", "footman@other_catalog.tres", "extra@entry_extra.tres",
		"linked@linked_entry.tres (in other_catalog.tres)"])
	assert_bool(model.set_cell(0, &"file", "x.tres", _undo)).is_false()
	assert_str(model.last_error).contains("read-only")
	# It filters and sorts like the other columns.
	var shown := model.view("other_catalog")
	assert_int(shown.size()).is_equal(2)
	var sorted := model.view("", -1, &"file")
	assert_str(model.cell_text(sorted[0], &"file")).is_equal("catalog.tres")
	assert_str(model.cell_text(sorted[sorted.size() - 1], &"file")).is_equal("other_catalog.tres")


# --- validation follows the catalog ---

func test_problems_follow_an_entry_after_its_catalog_is_reordered() -> void:
	var model := _model()
	var catalog := load(ROOT.path_join("catalog.tres")) as Catalog
	var reversed := catalog.entries.duplicate()
	reversed.reverse()
	catalog.entries = reversed
	model.refresh()
	assert_array(model.problems(_row(model, "footman"))).is_empty()
	assert_array(CohorsValidation.messages(model.problems(_row(model, "tower")))).is_equal(PackedStringArray(["'tower' is a building without a scene"]))


func test_every_entry_on_a_cycle_is_flagged_and_the_catalog_messages_are_unchanged() -> void:
	# a requires b and c, b requires a, c requires b: the walk reports one back edge, a -> b -> a, but c
	# is on the cycle c -> b -> a -> c.
	var a := _entry(&"a", CatalogEntry.Kind.UPGRADE, {})
	a.requires = [&"b", &"c"]
	var b := _entry(&"b", CatalogEntry.Kind.UPGRADE, {})
	b.requires = [&"a"]
	var c := _entry(&"c", CatalogEntry.Kind.UPGRADE, {})
	c.requires = [&"b"]
	var d := _entry(&"d", CatalogEntry.Kind.UPGRADE, {})
	d.requires = [&"a"]
	var catalog := Catalog.new()
	catalog.entries = [a, b, c, d]
	assert_array(catalog.get_warnings()).is_equal(PackedStringArray(["requires cycle: a -> b -> a"]))
	assert_array(catalog.get_entry_warnings(0)).is_equal(PackedStringArray(["requires cycle: a -> b -> a"]))
	assert_array(catalog.get_entry_warnings(1)).is_equal(PackedStringArray(["requires cycle: a -> b -> a"]))
	assert_array(catalog.get_entry_warnings(2)).is_equal(PackedStringArray(["requires cycle: c -> b -> a -> c"]))
	# d needs the cycle but is not on it.
	assert_array(catalog.get_entry_warnings(3)).is_empty()
	var all := catalog.get_all_entry_warnings()
	for i in catalog.entries.size():
		assert_array(all[i]).is_equal(catalog.get_entry_warnings(i))
	var self_loop := _entry(&"self", CatalogEntry.Kind.UPGRADE, {})
	self_loop.requires = [&"self"]
	catalog.entries = [self_loop]
	assert_array(catalog.get_entry_warnings(0)).is_equal(PackedStringArray(["requires cycle: self -> self"]))


func test_a_large_catalog_validates_every_row_in_one_pass() -> void:
	var catalog := Catalog.new()
	var entries: Array[CatalogEntry] = []
	for i in 1000:
		var entry := _entry(StringName("item_%d" % i), CatalogEntry.Kind.UPGRADE, {"gold": i})
		if i > 0:
			entry.requires = [StringName("item_%d" % (i - 1))]
		entries.append(entry)
	catalog.entries = entries
	var model := DataTableModel.new()
	model.set_resources([catalog])
	var started := Time.get_ticks_msec()
	var problem_count := 0
	for row in model.row_count():
		problem_count += model.problems(row).size()
	assert_int(problem_count).is_equal(0)
	# One catalog pass for the 1000 rows, not one per row.
	assert_int(Time.get_ticks_msec() - started).is_less(3000)


func test_an_empty_required_id_matches_an_entry_without_an_id() -> void:
	var nameless := _entry(&"", CatalogEntry.Kind.UPGRADE, {})
	nameless.requires = [&""]
	var catalog := Catalog.new()
	catalog.entries = [nameless]
	assert_bool(catalog.has_entry(&"")).is_true()
	assert_array(catalog.get_warnings()).is_equal(PackedStringArray(["entry 0 has no id"]))
	assert_array(catalog.get_entry_warnings(0)).is_equal(PackedStringArray(["entry 0 has no id"]))


func test_refresh_follows_entries_added_to_and_removed_from_a_catalog() -> void:
	var model := _model()
	var catalog := load(ROOT.path_join("catalog.tres")) as Catalog
	var extra := load(ROOT.path_join("entry_extra.tres")) as CatalogEntry
	var tower := catalog.get_entry(&"tower")
	# As an inspector edit would: drop the embedded tower, list the external extra entry.
	catalog.entries = [catalog.entries[0], catalog.entries[1], extra]
	model.refresh()
	assert_int(_row(model, "tower")).is_equal(-1)
	var extra_row := _row(model, "extra")
	assert_str(model.cell_text(extra_row, &"file")).is_equal("entry_extra.tres (in catalog.tres)")
	# The cost type only the tower named is gone with it.
	assert_array(model.column_keys()).not_contains([&"cost:stone"])
	# Putting it back (an undo) brings the row back.
	catalog.entries = [catalog.entries[0], catalog.entries[1], tower]
	model.refresh()
	assert_int(_row(model, "tower")).is_not_equal(-1)
	assert_str(model.cell_text(_row(model, "extra"), &"file")).is_equal("entry_extra.tres")


# --- the page ---

func test_the_data_page_is_in_the_plugin_table() -> void:
	assert_array(EditorModules.MODULES).contains([DATA_TABLE_MODULE])
	var module: EditorModule = (load(DATA_TABLE_MODULE) as Script).new()
	assert_str(module.main_screen_title()).is_equal("Data")
	var page: Control = auto_free(module.main_screen_page())
	assert_object(page).is_instanceof(DataTablePage)


func test_the_page_shows_the_table_and_edits_through_its_undo_history() -> void:
	var page: Control = auto_free(DataTablePage.new())
	page.undo_redo = _undo
	add_child(page)
	page.refresh_view(ROOT)
	_kept.append_array(page.model().rows)
	assert_array(page.column_titles()).contains(["Id", "Cost: gold", "Health", "File", "Problems"])
	# The Id column fits "footman" in the tree's font.
	var tree: Tree = page.tree()
	var text_width := tree.get_theme_font(&"font").get_string_size("footman", HORIZONTAL_ALIGNMENT_LEFT, -1, tree.get_theme_font_size(&"font_size")).x
	assert_float(float(page.column_minimum_width(0))).is_greater_equal(text_width)
	var file_column: int = page.column_titles().find("File")
	assert_float(float(page.column_minimum_width(file_column))).is_greater_equal(
		tree.get_theme_font(&"font").get_string_size("entry_extra.tres", HORIZONTAL_ALIGNMENT_LEFT, -1, tree.get_theme_font_size(&"font_size")).x)
	assert_str(tree.get_root().get_child(0).get_tooltip_text(file_column)).is_equal(page.model().rows[0].resource_path)
	assert_str(page.summary()).is_equal("4 of 4 CatalogEntry rows, 2 problems")
	assert_str(page.row_texts(0)[0]).is_equal("footman")
	assert_str(page.row_texts(2)[-1]).is_equal("'tower' is a building without a scene")
	assert_bool(page.edit_cell(0, &"cost:gold", "70")).is_true()
	await get_tree().process_frame
	assert_str(page.row_texts(0)[3]).is_equal("70")
	# Undo in the history redraws the page.
	_undo.undo()
	await get_tree().process_frame
	assert_str(page.row_texts(0)[3]).is_equal("40")
	# Cells take focus one by one, and a redraw keeps the selected cell.
	assert_int(tree.select_mode).is_equal(Tree.SELECT_SINGLE)
	tree.get_root().get_child(1).select(3)
	assert_bool(page.edit_cell(1, &"cost:gold", "21")).is_true()
	await get_tree().process_frame
	assert_array(page.selected_cell()).is_equal([1, 3])
	# Filtering and sorting only redraw: a change made outside the undo history shows after a history change.
	(page.model().rows[2] as CatalogEntry).kind = CatalogEntry.Kind.UPGRADE
	page.set_filter("")
	assert_str(page.row_texts(2)[-1]).is_equal("'tower' is a building without a scene")
	_undo.undo()
	await get_tree().process_frame
	assert_str(page.row_texts(2)[-1]).is_empty()
	(page.model().rows[2] as CatalogEntry).kind = CatalogEntry.Kind.BUILDING
	page.refresh_view(ROOT)
	assert_bool(page.edit_cell(0, &"cost:gold", "x")).is_false()
	assert_str(page.message()).contains("not an amount")
	page.set_filter("", CatalogEntry.Kind.BUILDING)
	assert_array(page.shown_rows()).is_equal(PackedInt32Array([2]))
	page.select_type(Type.BUILDING_DEFINITION)
	assert_array(page.column_titles()).is_equal(PackedStringArray(["Key", "Size", "Required work", "Passive work", "File", "Problems"]))


# --- the base-builder demo ---

func test_a_cost_edited_in_the_table_changes_the_base_builder_demo_after_save() -> void:
	# A copy of the demo catalog, so the test never writes the repository's file.
	DirAccess.make_dir_recursive_absolute(ROOT.path_join("demo"))
	var copy_path := ROOT.path_join("demo/base_builder_catalog.tres")
	assert_int(ResourceSaver.save((load(DEMO_CATALOG) as Catalog).duplicate(true), copy_path)).is_equal(OK)
	var model := DataTableModel.new()
	model.scan(ROOT.path_join("demo"))
	var row := _row(model, "footman")
	assert_str(model.owner_path(row)).is_equal(copy_path)
	assert_str(model.cell_text(row, &"cost:gold")).is_equal("40")
	assert_bool(model.set_cell(row, &"cost:gold", "25", _undo)).is_true()
	assert_int(ResourceSaver.save(load(copy_path))).is_equal(OK)

	var demo: Node = (load(DEMO_SCENE) as PackedScene).instantiate()
	demo.autoplay = false
	demo.catalog = ResourceLoader.load(copy_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	add_child(demo)
	auto_free(demo)
	assert_int(demo.unit_entry().cost["gold"]).is_equal(25)
	assert_bool(demo.place_building(Vector2(-4, 0))).is_true()
	var steps := 0
	while demo.gold() < 25 and steps < 1500:
		demo.step()
		steps += 1
	var before: int = demo.gold()
	assert_bool(demo.queue_unit()).is_true()
	assert_int(demo.gold()).is_equal(before - 25)
