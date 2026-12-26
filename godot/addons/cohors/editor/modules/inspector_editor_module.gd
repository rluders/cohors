@tool
extends EditorModule
## Shows CohorsValidation problems at the top of the inspector for every supported Resource
## (ModuleSpec, NavigationProfile, FormationLayout, MovementProfile, Catalog, MapDefinition, MatchSetup)
## (M7-01). Nodes keep using _get_configuration_warnings.

const InspectorPlugin := preload("res://addons/cohors/editor/modules/resource_warnings_inspector_plugin.gd")

var _inspector: EditorInspectorPlugin


func id() -> StringName:
	return &"inspectors"


func enter(plugin: Object) -> void:
	_inspector = InspectorPlugin.new()
	plugin.add_inspector_plugin(_inspector)


func exit(plugin: Object) -> void:
	if _inspector != null:
		plugin.remove_inspector_plugin(_inspector)
		_inspector = null
