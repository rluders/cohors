@tool
extends VBoxContainer
## The "Data" page of the Cohors main screen (#411): one DataTableModel table for the chosen type, with a
## text filter, a kind filter (CatalogEntry), sorting by a click on a column title, and the row's
## CohorsValidation problems in the last column. A cell edit goes through the editor's
## EditorUndoRedoManager, which marks the resource unsaved; the editor's save writes the .tres. Selecting
## a row opens its resource in the inspector. The project is scanned the first time the page is shown
## and on Refresh, not when the editor starts. Any change to the undo history (a table edit, an
## inspector edit, undo or redo) queues one model refresh and redraw; filtering and sorting only redraw.
## A redraw keeps the selected cell when its resource and column are still shown. Cells take keyboard
## focus one by one (Tree.SELECT_SINGLE). Each column is at least as wide as its widest cell or title, up
## to MAX_COLUMN_WIDTH.

## The widest a column's minimum width grows to fit its cells, before the editor scale.
const MAX_COLUMN_WIDTH := 240
## Room for the cell's margins and the sort arrow, before the editor scale.
const COLUMN_PADDING := 24

const Format := DataTableModel.Format

## The undo history edits go to. Null: the editor's EditorUndoRedoManager (tests set an UndoRedo).
var undo_redo: Object

var _model := DataTableModel.new()
var _root_path := "res://"
var _type := OptionButton.new()
var _filter := LineEdit.new()
var _kind := OptionButton.new()
var _summary := Label.new()
var _message := Label.new()
var _tree := Tree.new()
var _shown := PackedInt32Array()
var _keys: Array[StringName] = []
var _sort_key: StringName = &""
var _ascending := true
var _loaded := false
var _history: Object
var _fill_queued := false
var _refresh_queued := false
var _restoring := false
var _opened: Resource
## The resource of each drawn row, in tree order: what the selection pointed at, even after a rescan.
var _drawn: Array[Resource] = []
var _min_widths := PackedInt32Array()


func _init() -> void:
	name = "CohorsData"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var bar := HBoxContainer.new()
	for title in DataTableModel.TYPE_TITLES:
		_type.add_item(title)
	_type.item_selected.connect(func(index: int) -> void: select_type(index))
	bar.add_child(_type)
	_filter.placeholder_text = "Filter"
	_filter.clear_button_enabled = true
	_filter.custom_minimum_size.x = 160
	_filter.text_changed.connect(func(_text: String) -> void: _fill())
	bar.add_child(_filter)
	_kind.add_item("Every kind", 0)
	for name in DataTableModel.kind_names():
		_kind.add_item(name)
	_kind.item_selected.connect(func(_index: int) -> void: _fill())
	bar.add_child(_kind)
	var refresh := Button.new()
	refresh.text = "Refresh"
	refresh.pressed.connect(refresh_view)
	bar.add_child(refresh)
	_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_summary)
	add_child(bar)
	_message.modulate = Color(1.0, 0.45, 0.4)
	_message.visible = false
	add_child(_message)
	_tree.hide_root = true
	_tree.column_titles_visible = true
	_tree.select_mode = Tree.SELECT_SINGLE
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.item_edited.connect(_on_item_edited)
	_tree.item_selected.connect(_on_item_selected)
	_tree.cell_selected.connect(_on_item_selected)
	_tree.column_title_clicked.connect(func(column: int, _button: int) -> void: sort_by(column))
	add_child(_tree)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_VISIBILITY_CHANGED:
			if not _loaded and is_visible_in_tree():
				refresh_view()
		NOTIFICATION_ENTER_TREE:
			_history = _undo_redo()
			for signal_name in [&"version_changed", &"history_changed"]:
				if _history != null and _history.has_signal(signal_name) and not _history.is_connected(signal_name, _on_history_changed):
					_history.connect(signal_name, _on_history_changed)
		NOTIFICATION_EXIT_TREE:
			for signal_name in [&"version_changed", &"history_changed"]:
				if _history != null and _history.has_signal(signal_name) and _history.is_connected(signal_name, _on_history_changed):
					_history.disconnect(signal_name, _on_history_changed)
			_history = null


## The table model (for tests).
func model() -> DataTableModel:
	return _model


## Rescans the project (`root`, res:// by default) and redraws the table.
func refresh_view(root := "") -> void:
	if not root.is_empty():
		_root_path = root
	_loaded = true
	_model.scan(_root_path)
	_fill()


## Shows the table of a DataTableModel.TableType, scanning it.
func select_type(type: int) -> void:
	_type.select(type)
	_model = DataTableModel.new(type)
	_sort_key = &""
	_kind.visible = type == DataTableModel.TableType.CATALOG_ENTRY
	refresh_view()


## Sorts by the column at `column`; a second click on it reverses the order. The problems column does not sort.
func sort_by(column: int) -> void:
	if column >= _keys.size():
		return
	_ascending = not _ascending if _sort_key == _keys[column] else true
	_sort_key = _keys[column]
	_fill()


func set_filter(text: String, kind := -1) -> void:
	_filter.text = text
	_kind.select(kind + 1)
	_fill()


## Edits the cell of shown row `index` in column `key`, as typing `text` into it does. False, with the
## reason on the page, when the model refuses it.
func edit_cell(index: int, key: StringName, text: String) -> bool:
	var history := _undo_redo()
	if history == null:
		_show_message("No undo history: the table edits only in the editor.")
		return false
	if not _model.set_cell(_shown[index], key, text, history):
		_show_message(_model.last_error)
		_queue_fill()  # puts the shown text back
		return false
	_show_message("")
	_queue_fill()
	return true


## The texts of shown row `index`, one per column (the problems last) (for tests).
func row_texts(index: int) -> PackedStringArray:
	var texts := PackedStringArray()
	var item := _tree.get_root().get_child(index)
	for column in _tree.columns:
		texts.append(item.get_text(column))
	return texts


func shown_rows() -> PackedInt32Array:
	return _shown


func column_titles() -> PackedStringArray:
	var titles := PackedStringArray()
	for column in _tree.columns:
		titles.append(_tree.get_column_title(column))
	return titles


## The minimum width the table gives column `column` (for tests).
func column_minimum_width(column: int) -> int:
	return _min_widths[column] if column < _min_widths.size() else 0


## The tree that draws the table (for tests).
func tree() -> Tree:
	return _tree


func summary() -> String:
	return _summary.text


func message() -> String:
	return _message.text


func _fill() -> void:
	_fill_queued = false
	var keep := _selection()
	if _refresh_queued:
		_refresh_queued = false
		_model.refresh()
	var columns := _model.columns()
	_keys = _model.column_keys()
	_tree.clear()
	_tree.columns = columns.size() + 1
	for i in columns.size():
		var column := columns[i]
		var arrow := ""
		if column["key"] == _sort_key:
			arrow = " ▲" if _ascending else " ▼"
		_tree.set_column_title(i, column["title"] + arrow)
		_tree.set_column_expand(i, true)
		_tree.set_column_clip_content(i, true)
	_tree.set_column_title(columns.size(), "Problems")
	var root := _tree.create_item()
	var kind := _kind.selected - 1 if _kind.visible else -1
	_shown = _model.view(_filter.text, kind, _sort_key, _ascending)
	_drawn.clear()
	var problem_count := 0
	for row in _shown:
		var item := _tree.create_item(root)
		item.set_metadata(0, row)
		_drawn.append(_model.rows[row])
		item.set_tooltip_text(0, _model.rows[row].resource_path)
		for i in columns.size():
			var column := columns[i]
			item.set_text(i, _model.cell_text(row, column["key"]))
			item.set_editable(i, column["editable"])
			if column.has("file"):
				item.set_custom_color(i, Color(1, 1, 1, 0.6))
				item.set_tooltip_text(i, _model.rows[row].resource_path)
			elif not column["editable"]:
				item.set_custom_color(i, Color(1, 1, 1, 0.6))
				item.set_tooltip_text(i, "Read from the scene; edit it there.")
		var problems := _model.problems(row)
		problem_count += problems.size()
		var last := columns.size()
		item.set_text(last, "; ".join(CohorsValidation.messages(problems)))
		if not problems.is_empty():
			item.set_custom_color(last, Color(1.0, 0.45, 0.4) if CohorsValidation.has_errors(problems) else Color(1.0, 0.85, 0.4))
			item.set_tooltip_text(last, "\n".join(problems.map(func(result: Dictionary) -> String: return CohorsValidation.format(result))))
	_fit_columns()
	_restore_selection(keep)
	_summary.text = "%d of %d %s rows, %d problems" % [_shown.size(), _model.row_count(), DataTableModel.TYPE_TITLES[_model.table_type], problem_count]


func _on_item_edited() -> void:
	var item := _tree.get_edited()
	var column := _tree.get_edited_column()
	if item == null or column < 0 or column >= _keys.size():
		return
	edit_cell(item.get_index(), _keys[column], item.get_text(column))


# Opens the selected row's resource in the inspector, once per row (moving between its cells, or the
# selection a redraw restores, does not open it again).
func _on_item_selected() -> void:
	var item := _tree.get_selected()
	if item == null or _restoring:
		return
	var resource: Resource = _model.rows[int(item.get_metadata(0))]
	if resource == _opened:
		return
	_opened = resource
	if Engine.is_editor_hint():
		EditorInterface.edit_resource(resource)


# The selected cell as {resource, key}: the key is a column key, or &"" for the Problems column.
func _selection() -> Dictionary:
	var item := _tree.get_selected()
	if item == null or _tree.get_root() == null:
		return {}
	var column := _tree.get_selected_column()
	if item.get_index() >= _drawn.size():
		return {}
	return {"resource": _drawn[item.get_index()], "key": _keys[column] if column >= 0 and column < _keys.size() else &""}


func _restore_selection(keep: Dictionary) -> void:
	if keep.is_empty() or keep["resource"] == null:
		return
	var column := _keys.find(keep["key"]) if keep["key"] != &"" else _keys.size()
	if column < 0:
		return
	for item in _tree.get_root().get_children():
		if _drawn[item.get_index()] == keep["resource"]:
			_restoring = true
			item.select(column)
			_restoring = false
			_tree.scroll_to_item(item)
			return


## The selected cell as [shown row index, column], or [] (for tests).
func selected_cell() -> Array:
	var item := _tree.get_selected()
	return [] if item == null else [item.get_index(), _tree.get_selected_column()]


# Gives every column a minimum width that fits its title and its widest shown cell, capped.
func _fit_columns() -> void:
	var font := _tree.get_theme_font(&"font")
	var font_size := _tree.get_theme_font_size(&"font_size")
	var title_font := _tree.get_theme_font(&"title_button_font")
	var title_size := _tree.get_theme_font_size(&"title_button_font_size")
	var scale := _editor_scale()
	_min_widths.resize(_tree.columns)
	for column in _tree.columns:
		var widest := title_font.get_string_size(_tree.get_column_title(column), HORIZONTAL_ALIGNMENT_LEFT, -1, title_size).x
		for item in _tree.get_root().get_children():
			widest = maxf(widest, font.get_string_size(item.get_text(column), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
		var width := mini(ceili(widest + COLUMN_PADDING * scale), ceili(MAX_COLUMN_WIDTH * scale))
		_min_widths[column] = width
		_tree.set_column_custom_minimum_width(column, width)


static func _editor_scale() -> float:
	return EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0


# A table edit, an inspector edit, undo or redo changed the resources: refresh the model and redraw, once.
func _on_history_changed() -> void:
	if _loaded:
		_refresh_queued = true
		_queue_fill()


func _queue_fill() -> void:
	if _fill_queued:
		return
	_fill_queued = true
	_fill.call_deferred()


func _undo_redo() -> Object:
	if undo_redo != null:
		return undo_redo
	if Engine.is_editor_hint() and is_inside_tree():
		return EditorInterface.get_editor_undo_redo()
	return null


func _show_message(text: String) -> void:
	_message.text = text
	_message.visible = not text.is_empty()
