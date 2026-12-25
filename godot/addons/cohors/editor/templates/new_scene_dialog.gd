@tool
extends ConfirmationDialog
## The parameters dialog of the Cohors > New... menu (#396): name, folder, 2D or 3D and team for every
## template, the map size for an RTS map, and attack, speed and health for a unit. It only collects them:
## confirming emits create_requested, and the editor module writes the files (SceneTemplates.write).

const SceneTemplates := preload("res://addons/cohors/editor/templates/scene_templates.gd")
const TITLES := {
	SceneTemplates.MAP: "New RTS map",
	SceneTemplates.UNIT: "New unit",
	SceneTemplates.BUILDING: "New building",
	SceneTemplates.RESOURCE_NODE: "New resource node",
}
const DEFAULT_NAMES := {
	SceneTemplates.MAP: "Map",
	SceneTemplates.UNIT: "Unit",
	SceneTemplates.BUILDING: "Building",
	SceneTemplates.RESOURCE_NODE: "Resource node",
}

## Emitted on confirm with the template and its parameters (SceneTemplates.DEFAULTS keys).
signal create_requested(kind: StringName, params: Dictionary)

var kind: StringName = SceneTemplates.UNIT
var name_edit := LineEdit.new()
var folder_edit := LineEdit.new()
var dimension_option := OptionButton.new()
var team_spin := SpinBox.new()
var width_spin := SpinBox.new()
var height_spin := SpinBox.new()
var attack_option := OptionButton.new()
var speed_spin := SpinBox.new()
var health_spin := SpinBox.new()
var files_label := Label.new()

var _map_rows: Array[Control] = []
var _unit_rows: Array[Control] = []


func _init() -> void:
	min_size = Vector2i(420, 0)
	ok_button_text = "Create"
	var grid := GridContainer.new()
	grid.columns = 2
	add_child(grid)
	_row(grid, "Name", name_edit)
	_row(grid, "Folder", folder_edit)
	dimension_option.add_item("3D", 3)
	dimension_option.add_item("2D", 2)
	_row(grid, "Dimension", dimension_option)
	team_spin.max_value = 63
	_row(grid, "Team", team_spin)
	for spin: SpinBox in [width_spin, height_spin]:
		spin.min_value = SceneTemplates.MIN_MAP_CELLS
		spin.max_value = SceneTemplates.MAX_MAP_CELLS
		spin.suffix = "cells"
	width_spin.value = SceneTemplates.DEFAULTS["map_width"]
	height_spin.value = SceneTemplates.DEFAULTS["map_height"]
	_map_rows.append_array(_row(grid, "Map width", width_spin))
	_map_rows.append_array(_row(grid, "Map height", height_spin))
	attack_option.add_item("Melee")
	attack_option.set_item_metadata(0, SceneTemplates.MELEE)
	attack_option.add_item("Ranged")
	attack_option.set_item_metadata(1, SceneTemplates.RANGED)
	_unit_rows.append_array(_row(grid, "Attack", attack_option))
	speed_spin.min_value = 0.1
	speed_spin.max_value = 10000.0
	speed_spin.step = 0.1
	speed_spin.value = SceneTemplates.DEFAULT_SPEED_3D
	speed_spin.suffix = "units/s"
	_unit_rows.append_array(_row(grid, "Speed", speed_spin))
	health_spin.min_value = 1
	health_spin.max_value = 100000
	health_spin.value = SceneTemplates.DEFAULTS["health"]
	_unit_rows.append_array(_row(grid, "Health", health_spin))
	files_label.add_theme_color_override(&"font_color", Color(0.7, 0.7, 0.7))
	grid.add_child(Label.new())
	grid.add_child(files_label)
	dimension_option.item_selected.connect(_on_dimension_selected)
	name_edit.text_changed.connect(func(_text: String) -> void: _refresh())
	folder_edit.text_changed.connect(func(_text: String) -> void: _refresh())
	confirmed.connect(func() -> void: create_requested.emit(kind, params()))


## Shows the dialog for `template` (SceneTemplates.KINDS), with the files written under `folder`.
func open_for(template: StringName, folder: String = "res://") -> void:
	kind = template
	title = TITLES.get(template, "New scene")
	name_edit.text = DEFAULT_NAMES.get(template, "Scene")
	folder_edit.text = folder
	for row in _map_rows:
		row.visible = template == SceneTemplates.MAP
	for row in _unit_rows:
		row.visible = template == SceneTemplates.UNIT
	_refresh()
	if is_inside_tree():
		popup_centered()
		name_edit.grab_focus()
		name_edit.select_all()


## The parameters as SceneTemplates.write takes them.
func params() -> Dictionary:
	return {
		"name": name_edit.text,
		"folder": folder_edit.text,
		"dimension": dimension_option.get_selected_id(),
		"team": int(team_spin.value),
		"map_width": int(width_spin.value),
		"map_height": int(height_spin.value),
		"attack": attack_option.get_item_metadata(attack_option.selected),
		"speed": speed_spin.value,
		"health": int(health_spin.value),
	}


## Selects the dimension (2 or 3) and moves the speed to that dimension's default unit.
func set_dimension(dimension: int) -> void:
	dimension_option.select(dimension_option.get_item_index(dimension))
	_on_dimension_selected(dimension_option.selected)


func _on_dimension_selected(_index: int) -> void:
	var is_2d := dimension_option.get_selected_id() == 2
	speed_spin.value = SceneTemplates.DEFAULT_SPEED_2D if is_2d else SceneTemplates.DEFAULT_SPEED_3D
	speed_spin.suffix = "px/s" if is_2d else "m/s"
	_refresh()


func _refresh() -> void:
	var problem := SceneTemplates.validate(kind, params())
	get_ok_button().disabled = not problem.is_empty()
	if problem.is_empty():
		var names := PackedStringArray()
		for path in SceneTemplates.planned_files(kind, params()):
			names.append(path.get_file())
		files_label.text = "Writes " + ", ".join(names)
	else:
		files_label.text = problem


func _row(grid: GridContainer, text: String, field: Control) -> Array[Control]:
	var label := Label.new()
	label.text = text
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(label)
	grid.add_child(field)
	return [label, field] as Array[Control]
