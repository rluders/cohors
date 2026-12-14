@tool
extends RefCounted
## Registers the rows of plugin_types.gd and removes exactly what it registered (M0-07).
## The add and remove callables are EditorPlugin.add_custom_type / remove_custom_type in the editor,
## and recording fakes in tests.

var _registered: PackedStringArray = []


## Registers every valid row once. Returns one message per invalid row; valid rows are still registered.
func register_all(types: Array, add_custom_type: Callable) -> PackedStringArray:
	var errors: PackedStringArray = []
	for row: Dictionary in types:
		var error := validate_row(row)
		if not error.is_empty():
			errors.append(error)
			continue
		var type_name: String = row["name"]
		if _registered.has(type_name):
			continue
		var icon: Texture2D = null
		if not String(row["icon"]).is_empty():
			icon = load(row["icon"])
		add_custom_type.call(type_name, row["base"], load(row["script"]), icon)
		_registered.append(type_name)
	return errors


## Removes every type this registrar added, in reverse order.
func unregister_all(remove_custom_type: Callable) -> void:
	for index in range(_registered.size() - 1, -1, -1):
		remove_custom_type.call(_registered[index])
	_registered.clear()


func registered_types() -> PackedStringArray:
	return _registered.duplicate()


## Returns "" for a valid row, otherwise a message naming the problem.
static func validate_row(row: Dictionary) -> String:
	for key: String in ["name", "base", "script", "icon"]:
		if not row.has(key) or typeof(row[key]) != TYPE_STRING:
			return "plugin type row %s: missing or non-string '%s'" % [row, key]
	if String(row["name"]).is_empty():
		return "plugin type row %s: empty name" % [row]
	if not ClassDB.class_exists(row["base"]):
		return "plugin type '%s': unknown base class '%s'" % [row["name"], row["base"]]
	if not ResourceLoader.exists(row["script"]) or not load(row["script"]) is Script:
		return "plugin type '%s': script '%s' does not load" % [row["name"], row["script"]]
	var icon_path: String = row["icon"]
	if not icon_path.is_empty() and (not ResourceLoader.exists(icon_path) or not load(icon_path) is Texture2D):
		return "plugin type '%s': icon '%s' is not a Texture2D" % [row["name"], icon_path]
	return ""
