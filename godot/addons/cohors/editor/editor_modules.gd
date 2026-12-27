@tool
extends RefCounted
## The only list of editor modules the Cohors plugin enters (C-21, M7-01). A task that adds an editor
## feature appends its EditorModule script here. Order is the order modules are entered; they exit
## in reverse.

const MODULES: Array[String] = [
	"res://addons/cohors/editor/modules/inspector_editor_module.gd",
	"res://addons/cohors/editor/modules/module_graph_editor_module.gd",
	"res://addons/cohors/editor/modules/project_setup_editor_module.gd",
	"res://addons/cohors/editor/modules/scene_templates_editor_module.gd",
	"res://addons/cohors/editor/modules/gizmos_editor_module.gd",
	"res://addons/cohors/editor/modules/damage_matrix_editor_module.gd",
	"res://addons/cohors/editor/modules/overview_editor_module.gd",
	"res://addons/cohors/editor/modules/data_table_editor_module.gd",
]
