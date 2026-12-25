@tool
extends RefCounted
## Registers the rows of plugin_types.gd and removes exactly what it registered (M0-07).
## The add and remove callables are EditorPlugin.add_custom_type / remove_custom_type in the editor,
## and recording fakes in tests. No icon is passed: each row is its script's global class, and the editor
## shows the icon the script declares. Loading it here would also fail on a project's first import, when
## the plugin enters before the addon's SVGs are imported.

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
		add_custom_type.call(type_name, row["base"], load(row["script"]), null)
		_registered.append(type_name)
	return errors


## Removes every type this registrar added, in reverse order.
func unregister_all(remove_custom_type: Callable) -> void:
	for index in range(_registered.size() - 1, -1, -1):
		remove_custom_type.call(_registered[index])
	_registered.clear()


func registered_types() -> PackedStringArray:
	return _registered.duplicate()


## Names of the rows whose class is not in the global class cache yet. Reads the cache only, so it loads
## no script.
static func missing_classes(types: Array) -> PackedStringArray:
	var known := {}
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		known[String(entry["class"])] = true
	var missing: PackedStringArray = []
	for row: Dictionary in types:
		var type_name := String(row.get("name", ""))
		if not known.has(type_name):
			missing.append(type_name)
	return missing


## Returns "" for a valid row, otherwise a message naming the problem.
static func validate_row(row: Dictionary) -> String:
	for key: String in ["name", "base", "script"]:
		if not row.has(key) or typeof(row[key]) != TYPE_STRING:
			return "plugin type row %s: missing or non-string '%s'" % [row, key]
	if String(row["name"]).is_empty():
		return "plugin type row %s: empty name" % [row]
	if not ClassDB.class_exists(row["base"]):
		return "plugin type '%s': unknown base class '%s'" % [row["name"], row["base"]]
	if not ResourceLoader.exists(row["script"]) or not load(row["script"]) is Script:
		return "plugin type '%s': script '%s' does not load" % [row["name"], row["script"]]
	return ""
