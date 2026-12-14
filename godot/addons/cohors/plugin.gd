@tool
extends EditorPlugin
## Cohors editor plugin. Registers the node types listed in plugin_types.gd (M0-07, C-21).

const PluginTypes := preload("res://addons/cohors/plugin_types.gd")
const PluginTypeRegistrar := preload("res://addons/cohors/plugin_type_registrar.gd")

var _registrar := PluginTypeRegistrar.new()


func _enter_tree() -> void:
	for error in _registrar.register_all(PluginTypes.TYPES, add_custom_type):
		push_error("Cohors: " + error)


func _exit_tree() -> void:
	_registrar.unregister_all(remove_custom_type)
