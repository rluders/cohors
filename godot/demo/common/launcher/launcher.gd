extends Control
## Demo launcher (M0-11): lists the feature scenes from demo_catalog.tres with a 2D and a 3D button.

@export var catalog: DemoCatalog

@onready var _list: VBoxContainer = %List


func _ready() -> void:
	for entry in catalog.entries:
		_list.add_child(_build_row(entry))


func _build_row(entry: DemoEntry) -> Control:
	var row := HBoxContainer.new()
	row.name = entry.title
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var title := Label.new()
	title.text = entry.title
	title.add_theme_font_size_override("font_size", 24)
	var description := Label.new()
	description.text = entry.description
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_child(title)
	text.add_child(description)
	row.add_child(text)
	for variant in [["2D", entry.scene_2d], ["3D", entry.scene_3d]]:
		var button := Button.new()
		button.name = variant[0]
		button.text = variant[0]
		button.custom_minimum_size = Vector2(96, 48)
		button.disabled = String(variant[1]).is_empty()
		button.pressed.connect(open_scene.bind(variant[1]))
		row.add_child(button)
	return row


func open_scene(path: String) -> void:
	get_tree().change_scene_to_file(path)
