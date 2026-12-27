@tool
extends ConfirmationDialog
## The "Set up project" dialog: the plan of a CohorsProjectSetup, one line per item, and an Apply
## button that makes the listed additions and saves project.godot. Nothing outside the plan changes.
## The settings are applied in memory first, so after a failed save the plan has nothing left to add:
## Apply stays available until the store (setup.store, ProjectSettings by default) has saved them.

## Emitted after Apply, with one message per item that failed.
signal applied(errors: PackedStringArray)

var setup := CohorsProjectSetup.new()
var _folders := CheckBox.new()
var _templates := CheckBox.new()
var _list := RichTextLabel.new()
var _summary := Label.new()
## True from a failed save until a save succeeds.
var _unsaved := false


func _init() -> void:
	title = "Cohors: Set up project"
	ok_button_text = "Apply"
	var box := VBoxContainer.new()
	var intro := Label.new()
	intro.text = "Adds what is missing. Existing input actions, changed settings and existing files are kept."
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(intro)
	_folders.text = "Create the folder layout (%s)" % ", ".join(CohorsProjectSetup.FOLDERS)
	_folders.button_pressed = setup.create_folders
	_folders.toggled.connect(func(on: bool) -> void:
		setup.create_folders = on
		refresh_view())
	box.add_child(_folders)
	_templates.text = "Copy the Cohors script templates into res://%s/" % CohorsProjectSetup.TEMPLATE_TARGET
	_templates.button_pressed = setup.copy_templates
	_templates.toggled.connect(func(on: bool) -> void:
		setup.copy_templates = on
		refresh_view())
	box.add_child(_templates)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size = Vector2(700, 380)
	_list.selection_enabled = true
	box.add_child(_list)
	box.add_child(_summary)
	add_child(box)
	confirmed.connect(_apply)


## Re-reads the project and lists the plan.
func refresh_view() -> void:
	var items := setup.plan()
	var lines := PackedStringArray()
	for item in items:
		lines.append(CohorsProjectSetup.describe(item))
	_list.text = "\n".join(lines)
	var count := CohorsProjectSetup.changes(items).size()
	if count > 0:
		_summary.text = "%d change(s) to make." % count
	elif _unsaved:
		_summary.text = "The settings are not saved: Apply saves project.godot again."
	else:
		_summary.text = "Nothing to change: the project is set up."
	get_ok_button().disabled = count == 0 and not _unsaved


func _apply() -> void:
	var errors := setup.apply(setup.plan())
	var error: Error = setup.store.save()
	_unsaved = error != OK
	if _unsaved:
		errors.append("could not save project.godot: %s" % error_string(error))
	for message in errors:
		push_error("Cohors: " + message)
	applied.emit(errors)
