@tool
extends EditorModule
## The Cohors > New... menu (#396), under Project > Tools: an RTS map, a unit, a building and a resource node,
## in 2D or 3D. Each item opens the parameters dialog; confirming writes the template's scenes and .tres
## files (SceneTemplates.write) into the chosen folder and opens the new scene.

const SceneTemplates := preload("res://addons/cohors/editor/templates/scene_templates.gd")
const NewSceneDialog := preload("res://addons/cohors/editor/templates/new_scene_dialog.gd")
const MENU_NAME := "Cohors"
## The menu items, in order; an item's id is its index here.
const ITEMS: Array[Dictionary] = [
	{"label": "New RTS map...", "kind": SceneTemplates.MAP},
	{"label": "New unit...", "kind": SceneTemplates.UNIT},
	{"label": "New building...", "kind": SceneTemplates.BUILDING},
	{"label": "New resource node...", "kind": SceneTemplates.RESOURCE_NODE},
]

var menu: PopupMenu
var dialog: ConfirmationDialog
var _error_dialog: AcceptDialog
## The last write() result, for tests and the error dialog.
var last_result: Dictionary = {}
## Where add_missing_input_actions() reads, writes and saves the input actions: ProjectSettings, or a
## test fake with has_setting, set_setting and save.
var store: Object = ProjectSettings


func id() -> StringName:
	return &"scene_templates"


func enter(plugin: Object) -> void:
	menu = PopupMenu.new()
	for i in ITEMS.size():
		menu.add_item(ITEMS[i]["label"], i)
	menu.id_pressed.connect(_on_item)
	dialog = NewSceneDialog.new()
	dialog.create_requested.connect(create)
	_error_dialog = AcceptDialog.new()
	_error_dialog.title = "Cohors"
	if plugin is Node:
		(plugin as Node).add_child(dialog)
		(plugin as Node).add_child(_error_dialog)
	plugin.add_tool_submenu_item(MENU_NAME, menu)


func exit(plugin: Object) -> void:
	if menu != null:
		plugin.remove_tool_menu_item(MENU_NAME)
		# The editor frees a removed submenu; free it here only if it did not.
		if is_instance_valid(menu):
			menu.queue_free()
		menu = null
	for window: Window in [dialog, _error_dialog]:
		if window == null:
			continue
		if window.is_inside_tree():
			window.queue_free()
		else:
			window.free()
	dialog = null
	_error_dialog = null


## Opens the dialog for template `kind`, writing into the FileSystem dock's current folder.
func open(kind: StringName) -> void:
	var folder := "res://"
	if Engine.is_editor_hint() and dialog.is_inside_tree():
		folder = EditorInterface.get_current_directory()
	dialog.open_for(kind, folder)


## Writes template `kind` with `params`; in the editor, adds the input actions a new map needs, refreshes
## the FileSystem dock and opens the new scene, or shows the problem.
func create(kind: StringName, params: Dictionary) -> void:
	last_result = SceneTemplates.write(kind, params)
	if not Engine.is_editor_hint() or not _error_dialog.is_inside_tree():
		return
	if not String(last_result["error"]).is_empty():
		_error_dialog.dialog_text = String(last_result["error"])
		_error_dialog.popup_centered()
		return
	if kind == SceneTemplates.MAP:
		add_missing_input_actions()
	var filesystem := EditorInterface.get_resource_filesystem()
	for path: String in last_result["files"]:
		filesystem.update_file(path)
	EditorInterface.open_scene_from_path(last_result["scene"])


## A new map runs on Play only if the project has the input actions its managers read: add the missing
## ones (SceneTemplates.INPUT_ACTIONS) to the project settings, where the user can rebind them, and save
## project.godot. When the save fails, the actions are removed again, so the next map retries them.
func add_missing_input_actions() -> Error:
	var missing := SceneTemplates.missing_input_actions(store)
	if missing.is_empty():
		return OK
	for action in missing:
		store.set_setting("input/" + action, SceneTemplates.input_action_setting(action))
	var error: Error = store.save()
	if error != OK:
		for action in missing:
			store.set_setting("input/" + action, null)
		push_error("Cohors: cannot save the input actions %s (%s)." % [", ".join(missing), error_string(error)])
		return error
	print("Cohors: added the input actions %s (Project Settings > Input Map)." % ", ".join(missing))
	return OK


func _on_item(item: int) -> void:
	open(ITEMS[item]["kind"])
