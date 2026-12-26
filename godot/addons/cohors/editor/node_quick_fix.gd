@tool
class_name NodeQuickFix
extends RefCounted
## Applies the quick fixes a Cohors node offers for its configuration warnings (#398,
## `get_configuration_fixes`, see NodeWarnings) as one undoable action, and builds the box the inspector
## shows above such a node. A plain class, so it is testable outside the editor: `undo_redo` is the
## editor's EditorUndoRedoManager there, and an UndoRedo in tests.
##
## A fix is a Dictionary:
##   {label, property, value}                 sets `property` of the node to `value`
##   {label, add_component, name, entity}     adds a `name` node with script `add_component` under the
##                                            entity's Components node (made when missing), owned by
##                                            the entity, so it is saved with its scene


## The quick fixes `node` offers now; empty for a node without get_configuration_fixes().
static func fixes_of(node: Node) -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	if node != null and node.has_method("get_configuration_fixes"):
		fixes.assign(node.call("get_configuration_fixes"))
	return fixes


## Applies `fix` (one of fixes_of(node)) through `undo_redo` as one action named after its label, and
## refreshes `node`'s warnings on do and undo. Returns false, changing nothing, for a malformed fix.
static func apply(node: Node, fix: Dictionary, undo_redo: Object) -> bool:
	if fix.has("property"):
		var property: StringName = fix["property"]
		undo_redo.create_action(fix["label"])
		undo_redo.add_do_property(node, property, fix["value"])
		undo_redo.add_undo_property(node, property, node.get(property))
	elif fix.has("add_component"):
		var entity := fix.get("entity") as Node
		var script := fix["add_component"] as Script
		if entity == null or script == null:
			return false
		undo_redo.create_action(fix["label"])
		var container := entity.get_node_or_null(^"Components")
		if container == null:
			container = Node.new()
			container.name = "Components"
			_method(undo_redo, true, entity, &"add_child", [container, true])
			_method(undo_redo, true, container, &"set_owner", [entity])
			_method(undo_redo, false, entity, &"remove_child", [container])
			undo_redo.add_do_reference(container)
		var component := Node.new()
		component.set_script(script)
		component.name = fix.get("name", script.get_global_name())
		_method(undo_redo, true, container, &"add_child", [component, true])
		_method(undo_redo, true, component, &"set_owner", [entity])
		_method(undo_redo, false, container, &"remove_child", [component])
		undo_redo.add_do_reference(component)
	else:
		return false
	_method(undo_redo, true, node, &"update_configuration_warnings")
	_method(undo_redo, false, node, &"update_configuration_warnings")
	undo_redo.commit_action()
	return true


## The inspector box for `node`: one button per quick fix, which applies it through `undo_redo` and then
## calls `on_applied`. Null when the node offers none.
static func build_panel(node: Node, undo_redo: Object, on_applied := Callable()) -> Control:
	var fixes := fixes_of(node)
	if fixes.is_empty():
		return null
	var box := VBoxContainer.new()
	box.name = "CohorsQuickFixes"
	var title := Label.new()
	title.text = "Cohors quick fixes"
	title.modulate = Color(1.0, 0.85, 0.4)
	box.add_child(title)
	for fix in fixes:
		var button := Button.new()
		button.text = fix["label"]
		button.pressed.connect(func() -> void:
			if apply(node, fix, undo_redo) and on_applied.is_valid():
				on_applied.call())
		box.add_child(button)
	return box


# add_do_method / add_undo_method: UndoRedo takes a Callable, EditorUndoRedoManager an object and a method.
static func _method(undo_redo: Object, do: bool, object: Object, method: StringName, args: Array = []) -> void:
	if undo_redo is UndoRedo:
		var callable := Callable(object, method).bindv(args)
		if do:
			undo_redo.add_do_method(callable)
		else:
			undo_redo.add_undo_method(callable)
	else:
		undo_redo.callv(&"add_do_method" if do else &"add_undo_method", [object, method] + args)
