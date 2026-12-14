extends GdUnitTestSuite
## M0-11: the demo layout, the launcher, and a headless boot of every scene in the demo catalog.

const CATALOG := "res://demo/common/launcher/demo_catalog.tres"
const LAUNCHER := "res://demo/launcher.tscn"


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


func test_catalog_entries_are_complete() -> void:
	var catalog: DemoCatalog = load(CATALOG)
	assert_array(catalog.entries).is_not_empty()
	for entry in catalog.entries:
		assert_str(entry.title).is_not_empty()
		assert_str(entry.description).is_not_empty()
		assert_array(entry.scenes()).is_not_empty()
		for path in entry.scenes():
			assert_bool(ResourceLoader.exists(path)).override_failure_message("missing scene %s" % path).is_true()


func test_every_catalog_scene_boots_headless() -> void:
	var catalog: DemoCatalog = load(CATALOG)
	for path in catalog.all_scenes():
		var packed: PackedScene = load(path)
		assert_object(packed).override_failure_message("cannot load %s" % path).is_not_null()
		var scene: Node = packed.instantiate()
		add_child(scene)
		for i in 5:
			await get_tree().process_frame
		assert_bool(scene.is_inside_tree()).override_failure_message("%s did not stay in the tree" % path).is_true()
		scene.queue_free()
		await get_tree().process_frame


func test_launcher_lists_every_entry_with_2d_and_3d_buttons() -> void:
	var launcher: Control = auto_free(load(LAUNCHER).instantiate())
	add_child(launcher)
	await await_idle_frame()
	var catalog: DemoCatalog = load(CATALOG)
	var list: VBoxContainer = launcher.get_node("%List")
	assert_int(list.get_child_count()).is_equal(catalog.entries.size())
	for entry in catalog.entries:
		var row := list.get_node(NodePath(entry.title))
		assert_bool((row.get_node("2D") as Button).disabled).is_equal(entry.scene_2d.is_empty())
		assert_bool((row.get_node("3D") as Button).disabled).is_equal(entry.scene_3d.is_empty())
