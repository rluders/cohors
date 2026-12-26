@tool
extends EditorInspectorPlugin
## The quick fixes of a Cohors node's configuration warnings (#398) at the top of its inspector, above
## the warnings Godot already shows there. Each button is one undoable action (NodeQuickFix).


func _can_handle(object: Object) -> bool:
	return object is Node and not NodeQuickFix.fixes_of(object as Node).is_empty()


func _parse_begin(object: Object) -> void:
	var node := object as Node
	var panel := NodeQuickFix.build_panel(node, EditorInterface.get_editor_undo_redo(), _refresh.bind(node))
	if panel != null:
		add_custom_control(panel)


# Re-inspects the node so the box lists only the fixes still offered.
func _refresh(node: Node) -> void:
	if is_instance_valid(node):
		EditorInterface.inspect_object(node, "", true)
