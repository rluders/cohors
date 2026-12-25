# meta-name: Cohors editor module
# meta-description: An editor feature the Cohors plugin enters and exits (C-21).
# meta-default: true
@tool
extends EditorModule
## Add this script's path to addons/cohors/editor/editor_modules.gd. The project setting
## `cohors/editor/<id>` set to false turns it off. exit() must undo everything enter() added.

var _dock: Control


func id() -> StringName:
	return &"my_editor_module"


func enter(plugin: Object) -> void:
	_dock = Label.new()
	_dock.name = "MyEditorModule"
	(_dock as Label).text = "My editor module"
	plugin.add_control_to_bottom_panel(_dock, "My module")


func exit(plugin: Object) -> void:
	if _dock != null:
		plugin.remove_control_from_bottom_panel(_dock)
		_dock.queue_free()
		_dock = null
