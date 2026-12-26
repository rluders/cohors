@tool
extends EditorModule
## Shows CohorsValidation problems at the top of the inspector for every supported Resource
## (ModuleSpec, NavigationProfile, FormationLayout, MovementProfile, Catalog, MapDefinition, MatchSetup)
## (M7-01). Nodes warn through _get_configuration_warnings, and the quick fixes they offer get buttons at
## the top of their inspector (#398, NodeQuickFix).

const InspectorPlugin := preload("res://addons/cohors/editor/modules/resource_warnings_inspector_plugin.gd")
const QuickFixPlugin := preload("res://addons/cohors/editor/modules/node_quick_fix_inspector_plugin.gd")

var _inspector: EditorInspectorPlugin
var _quick_fixes: EditorInspectorPlugin


func id() -> StringName:
	return &"inspectors"


func enter(plugin: Object) -> void:
	_inspector = InspectorPlugin.new()
	plugin.add_inspector_plugin(_inspector)
	_quick_fixes = QuickFixPlugin.new()
	plugin.add_inspector_plugin(_quick_fixes)


func exit(plugin: Object) -> void:
	if _inspector != null:
		plugin.remove_inspector_plugin(_inspector)
		_inspector = null
	if _quick_fixes != null:
		plugin.remove_inspector_plugin(_quick_fixes)
		_quick_fixes = null
