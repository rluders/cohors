extends GdUnitTestSuite
## M0-11 / #300: the demo layout, the entries discovered from demo_entry.tres files, and a headless
## boot of every discovered scene. The launcher's cards and pages are in test_demo_front_door.gd (#489).

const LAUNCHER := "res://demo/launcher.tscn"
const FIXTURES := "res://tests/fixtures/demo_discovery/"
## The launcher order when the shared catalog was replaced by per-folder entries (#300). New demos
## need not be added: the test checks these keep their relative order wherever new rows land.
const CATALOG_ORDER := [
	"Sandbox", "Navigation overlay", "Formation layouts", "Movement", "Movement domains",
	"Crowd stress", "Presentation adapters", "MultiMesh crowd", "Simulation 5k", "Base builder",
	"Combat and squads", "Projectiles", "Squads", "Line of fire", "Vision overlay", "Cover and terrain", "Harvesting",
	"Control points", "Team modifiers", "Construction",
]


func test_main_scene_is_the_launcher() -> void:
	assert_str(ProjectSettings.get_setting("application/run/main_scene")).is_equal(LAUNCHER)


func test_demo_folder_holds_only_the_launcher_common_and_feature_folders() -> void:
	var dir := DirAccess.open("res://demo")
	var files := Array(dir.get_files()).filter(func(name: String) -> bool: return not name.ends_with(".uid"))
	assert_array(files).contains_exactly(["launcher.tscn"])
	var folders := Array(dir.get_directories())
	assert_array(folders).contains(["common"])
	for folder: String in folders:
		if folder == "common":
			continue
		assert_bool(FileAccess.file_exists("res://demo/%s/README.md" % folder)).override_failure_message(
			"demo/%s has no README.md" % folder).is_true()


func test_discovery_keeps_the_launcher_order() -> void:
	var titles := DemoCatalog.discover().map(func(entry: DemoEntry) -> String: return entry.title)
	var kept := titles.filter(func(title: String) -> bool: return CATALOG_ORDER.has(title))
	assert_array(kept).is_equal(CATALOG_ORDER)


func test_discovery_sorts_by_order_then_title_and_skips_folders_without_an_entry() -> void:
	var titles := DemoCatalog.discover(FIXTURES).map(func(entry: DemoEntry) -> String: return entry.title)
	assert_array(titles).is_equal(["Bravo", "Zulu", "Alpha late"])


func test_every_demo_folder_with_a_scene_has_an_entry() -> void:
	for folder: String in DirAccess.get_directories_at("res://demo"):
		if folder == "common":
			continue
		var has_scene := Array(DirAccess.get_files_at("res://demo/" + folder)).any(
			func(name: String) -> bool: return name.ends_with(".tscn"))
		if has_scene:
			assert_bool(ResourceLoader.exists("res://demo/%s/demo_entry.tres" % folder)).override_failure_message(
				"demo/%s has scenes but no demo_entry.tres" % folder).is_true()


func test_entries_are_complete_and_point_into_their_own_folder() -> void:
	var entries := DemoCatalog.discover()
	assert_array(entries).is_not_empty()
	for entry in entries:
		var folder := entry.resource_path.get_base_dir() + "/"
		assert_str(entry.title).is_not_empty()
		assert_str(entry.description).is_not_empty()
		assert_array(entry.scenes()).is_not_empty()
		for path in entry.scenes():
			assert_str(path).override_failure_message("%s lives outside %s" % [path, folder]).starts_with(folder)
			assert_bool(ResourceLoader.exists(path)).override_failure_message("missing scene %s" % path).is_true()


func test_every_demo_scene_boots_headless() -> void:
	for path in DemoCatalog.all_scenes(DemoCatalog.discover()):
		var packed: PackedScene = load(path)
		assert_object(packed).override_failure_message("cannot load %s" % path).is_not_null()
		var scene: Node = packed.instantiate()
		add_child(scene)
		for i in 5:
			await get_tree().process_frame
		assert_bool(scene.is_inside_tree()).override_failure_message("%s did not stay in the tree" % path).is_true()
		scene.queue_free()
		await get_tree().process_frame


func test_projectiles_demo_is_listed_with_2d_and_3d_scenes() -> void:
	var entries := DemoCatalog.discover().filter(func(entry: DemoEntry) -> bool: return entry.title == "Projectiles")
	assert_int(entries.size()).is_equal(1)
	var entry: DemoEntry = entries[0]
	assert_str(entry.scene_2d).is_equal("res://demo/projectiles/projectile_2d.tscn")
	assert_str(entry.scene_3d).is_equal("res://demo/projectiles/projectile_3d.tscn")


func test_every_entry_has_a_summary_and_a_known_category() -> void:
	for entry in DemoCatalog.discover():
		assert_str(entry.summary).override_failure_message("%s has no summary" % entry.title).is_not_empty()
		assert_bool(DemoCatalog.CATEGORIES.has(entry.category)).override_failure_message(
			"%s has the category '%s', not one of DemoCatalog.CATEGORIES" % [entry.title, entry.category]).is_true()
		assert_str(entry.controls).override_failure_message("%s has no controls" % entry.title).is_not_empty()
