@tool
extends EditorModule
## Project > Tools > Cohors: Set up project... (#395): a dialog that lists what CohorsProjectSetup
## would change (input actions, settings, the C# build, folders, script templates) and applies it.

const ProjectSetupDialog := preload("res://addons/cohors/editor/modules/project_setup_dialog.gd")
const MENU_ITEM := "Cohors: Set up project..."

var _dialog: ConfirmationDialog


func id() -> StringName:
	return &"project_setup"


func enter(plugin: Object) -> void:
	plugin.add_tool_menu_item(MENU_ITEM, _open)


func exit(plugin: Object) -> void:
	plugin.remove_tool_menu_item(MENU_ITEM)
	if _dialog != null:
		_dialog.queue_free()
		_dialog = null


func _open() -> void:
	if _dialog == null:
		_dialog = ProjectSetupDialog.new()
		_dialog.applied.connect(_on_applied)
		EditorInterface.get_base_control().add_child(_dialog)
	_dialog.refresh_view()
	_dialog.popup_centered_clamped(Vector2i(760, 560), 0.8)


func _on_applied(_errors: PackedStringArray) -> void:
	EditorInterface.get_resource_filesystem().scan()
