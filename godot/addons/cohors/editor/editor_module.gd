@tool
class_name EditorModule
extends RefCounted
## IEditorModule (C-21, M7-01): one optional editor feature. Subclass it, override the three methods,
## and add the script to editor_modules.gd. A module that draws over the 2D viewport also overrides
## handles() and the two forward_canvas_* methods (#397); the plugin forwards its own callbacks to them.
## The plugin enters every enabled module on load and exits it on unload; a project turns a module off
## with the project setting `cohors/editor/<id>` (bool, default true). A module must undo in exit() everything enter() added.


## Stable id, e.g. &"inspectors". Unique among editor modules.
func id() -> StringName:
	return &""


## Adds the module's inspector plugins, docks, and menu entries to `plugin` (the EditorPlugin; typed Object so tests can pass a fake).
func enter(_plugin: Object) -> void:
	pass


## Removes what enter() added.
func exit(_plugin: Object) -> void:
	pass


## True when the module wants the 2D viewport callbacks for `object`, the object being edited.
func handles(_object: Object) -> bool:
	return false


## Draws over the 2D viewport (EditorPlugin._forward_canvas_draw_over_viewport) while handles() is true.
func forward_canvas_draw_over_viewport(_overlay: Control) -> void:
	pass


## 2D viewport input (EditorPlugin._forward_canvas_gui_input) while handles() is true; true consumes it.
func forward_canvas_gui_input(_event: InputEvent) -> bool:
	return false
