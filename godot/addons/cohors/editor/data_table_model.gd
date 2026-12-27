@tool
class_name DataTableModel
extends RefCounted
## The Cohors data table without the UI (#411): every resource of one type in the project as a row and
## its key fields as columns, for CatalogEntry, BuildingDefinition and AbilityDefinition. The scan is
## validate_project.gd's directory walk (CohorsValidation.find_files) over every .tres/.res, and a row
## is that file's resource or one of its built-in sub-resources (the entries inside a Catalog).
##
## The table edits the resources themselves: there is no second data format (M7-01). An edit is one
## undo action through the `undo_redo` given to set_cell (the editor passes its EditorUndoRedoManager,
## which marks the resource unsaved; the editor's save writes the .tres). The model never saves.
##
## Unit stats that live in the produced scene (AttackComponent and DamageableComponent exports) are
## read-only columns, read from the PackedScene's SceneState without instancing it.
##
## Clean-install rule (#370, #371): the C# definitions are detected by their script path and read and
## written with `get` and `set`, so this script never names a C# type.

enum TableType { CATALOG_ENTRY, BUILDING_DEFINITION, ABILITY_DEFINITION }

## How a column's value is shown, parsed and sorted.
enum Format { TEXT, NAME, INT, FLOAT, ENUM, FLAGS, LIST, KEY, VECTOR2, COST }

const TYPE_TITLES: PackedStringArray = ["CatalogEntry", "BuildingDefinition", "AbilityDefinition"]
const BUILDING_DEFINITION_SCRIPT := "res://addons/cohors/dotnet/Construction/BuildingDefinition.cs"
const ABILITY_DEFINITION_SCRIPT := "res://addons/cohors/dotnet/Gameplay/AbilityDefinition.cs"
const ATTACK_SCRIPT := "res://addons/cohors/features/combat/attack_component.gd"
const DAMAGEABLE_SCRIPT := "res://addons/cohors/features/combat/damageable_component.gd"
## Cost columns are keyed "cost:<resource type>".
const COST_PREFIX := "cost:"
## TargetLayers with every bit set (TargetLayerMask.All).
const ALL_LAYERS := 0xFFFFFFFF
const _MAX_SCENE_DEPTH := 8

## Columns before and after the cost columns of a CatalogEntry table, and the columns of the others.
## Row keys: key, title, property, format; `component` (a script path) makes a read-only scene column.
## Every table ends with the read-only File column (file_label).
const _ENTRY_HEAD: Array[Dictionary] = [
	{"key": &"id", "title": "Id", "property": &"id", "format": Format.NAME},
	{"key": &"name", "title": "Name", "property": &"display_name", "format": Format.TEXT},
	{"key": &"kind", "title": "Kind", "property": &"kind", "format": Format.ENUM},
]
const _ENTRY_TAIL: Array[Dictionary] = [
	{"key": &"time", "title": "Time", "property": &"time", "format": Format.FLOAT},
	{"key": &"population", "title": "Population", "property": &"population", "format": Format.INT},
	{"key": &"requires", "title": "Requires", "property": &"requires", "format": Format.LIST},
	{"key": &"hotkey", "title": "Hotkey", "property": &"hotkey", "format": Format.KEY},
	{"key": &"health", "title": "Health", "property": &"max_health", "format": Format.INT, "component": DAMAGEABLE_SCRIPT},
	{"key": &"armor_class", "title": "Armor class", "property": &"armor_class", "format": Format.NAME, "component": DAMAGEABLE_SCRIPT},
	{"key": &"damage", "title": "Damage", "property": &"damage", "format": Format.INT, "component": ATTACK_SCRIPT},
	{"key": &"attack_range", "title": "Attack range", "property": &"attack_range", "format": Format.FLOAT, "component": ATTACK_SCRIPT},
	{"key": &"attack_cooldown", "title": "Attack cooldown", "property": &"cooldown", "format": Format.FLOAT, "component": ATTACK_SCRIPT},
	{"key": &"attack_damage_type", "title": "Attack damage type", "property": &"damage_type", "format": Format.NAME, "component": ATTACK_SCRIPT},
]
const _FILE_COLUMN := {"key": &"file", "title": "File", "property": &"", "format": Format.TEXT, "file": true}
const _BUILDING_COLUMNS: Array[Dictionary] = [
	{"key": &"key", "title": "Key", "property": &"DefinitionKey", "format": Format.TEXT},
	{"key": &"size", "title": "Size", "property": &"Size", "format": Format.VECTOR2},
	{"key": &"required_work", "title": "Required work", "property": &"RequiredWork", "format": Format.INT},
	{"key": &"passive_work", "title": "Passive work", "property": &"PassiveWorkPerTick", "format": Format.INT},
]
const _ABILITY_COLUMNS: Array[Dictionary] = [
	{"key": &"id", "title": "Id", "property": &"Id", "format": Format.TEXT},
	{"key": &"cooldown", "title": "Cooldown", "property": &"CooldownSeconds", "format": Format.FLOAT},
	{"key": &"range", "title": "Range", "property": &"Range", "format": Format.FLOAT},
	{"key": &"target_rule", "title": "Target rule", "property": &"TargetRule", "format": Format.ENUM},
	{"key": &"amount", "title": "Amount", "property": &"Amount", "format": Format.INT},
	{"key": &"damage_type", "title": "Damage type", "property": &"DamageType", "format": Format.INT},
	{"key": &"target_layers", "title": "Target layers", "property": &"TargetLayers", "format": Format.FLAGS},
]

var table_type: TableType
## The scanned resources, in file order and, inside a file, in property order.
var rows: Array[Resource] = []
## Why the last set_cell was refused; empty after a success.
var last_error := ""
var _columns: Array[Dictionary] = []
## CatalogEntry instance id -> [Catalog, ...]: the scanned catalogs that list it (by identity; the
## index is looked up when validating, so a reordered catalog still validates the right entry).
var _owners := {}
## Every Catalog the scan found, kept so its entries' owners stay valid.
var _catalogs: Array[Resource] = []
## Catalog instance id -> {results: CohorsValidation.validate_catalog_entries, indices: entry instance
## id -> its indices}, until refresh() or set_cell.
var _problem_cache := {}
## The resources the rows were collected from (the scanned files): refresh() walks them again.
var _roots: Array[Resource] = []
## "scene instance id:script path" -> scene_component(), until refresh().
var _scene_cache := {}


func _init(type := TableType.CATALOG_ENTRY) -> void:
	table_type = type
	_refresh_columns()


## True when `resource` is a row of a `type` table.
static func matches(type: TableType, resource: Resource) -> bool:
	if resource == null:
		return false
	match type:
		TableType.CATALOG_ENTRY:
			return resource is CatalogEntry
		TableType.BUILDING_DEFINITION:
			return _has_script(resource, BUILDING_DEFINITION_SCRIPT)
		TableType.ABILITY_DEFINITION:
			return _has_script(resource, ABILITY_DEFINITION_SCRIPT)
	return false


## Re-reads the project: every row of this type under `root` (skipping CohorsValidation.SKIPPED_DIRECTORIES).
func scan(root := "res://") -> void:
	var found: Array[Resource] = []
	for path in CohorsValidation.find_files(root, ["tres", "res"]):
		var resource := load(path) as Resource
		if resource != null:
			found.append(resource)
	set_resources(found)


## Fills the rows from `resources` (and their built-in sub-resources), as scan() does with the files it loads.
func set_resources(resources: Array) -> void:
	_roots.clear()
	for resource: Resource in resources:
		if resource != null:
			_roots.append(resource)
	refresh()


## Re-reads everything the table derives from the resources, without loading files again: the rows
## (walking the scanned resources, so an entry added to or removed from a Catalog appears or leaves),
## which catalogs list each entry, the columns (a cost type an undo brought back, say), and the cached
## problems and scene stats. Call it after the resources change: set_cell does; the page does on every
## undo-history change. Filtering and sorting (view) reuse what it computed.
func refresh() -> void:
	rows.clear()
	_owners.clear()
	_catalogs.clear()
	_problem_cache.clear()
	_scene_cache.clear()
	var seen := {}
	for resource in _roots:
		_collect(resource, seen)
	_refresh_columns()


## Rebuilds the columns from the rows (the cost columns are the resource types the entries name).
func _refresh_columns() -> void:
	_columns.clear()
	match table_type:
		TableType.CATALOG_ENTRY:
			_columns.append_array(_ENTRY_HEAD)
			for type in cost_types():
				_columns.append({"key": StringName(COST_PREFIX + type), "title": "Cost: %s" % type, "property": &"cost", "format": Format.COST, "resource_type": type})
			_columns.append_array(_ENTRY_TAIL)
		TableType.BUILDING_DEFINITION:
			_columns.append_array(_BUILDING_COLUMNS)
		TableType.ABILITY_DEFINITION:
			_columns.append_array(_ABILITY_COLUMNS)
	_columns.append(_FILE_COLUMN)


## The columns, in order: Dictionaries {key, title, property, format, editable}.
func columns() -> Array[Dictionary]:
	var list: Array[Dictionary] = []
	for column in _columns:
		var copy := column.duplicate()
		copy["editable"] = not column.has("component") and not column.has("file")
		list.append(copy)
	return list


func column_keys() -> Array[StringName]:
	var keys: Array[StringName] = []
	for column in _columns:
		keys.append(column["key"])
	return keys


## Sorted resource types named by any entry's cost.
func cost_types() -> PackedStringArray:
	var types := PackedStringArray()
	if table_type != TableType.CATALOG_ENTRY:
		return types
	for resource in rows:
		for type: String in (resource as CatalogEntry).cost:
			if not type in types:
				types.append(type)
	types.sort()
	return types


func row_count() -> int:
	return rows.size()


## The id, key or path that names `row` in messages and undo actions.
func row_label(row: int) -> String:
	var resource := rows[row]
	var property: StringName = _columns[0]["property"]
	var label := str(resource.get(property))
	return label if not label.is_empty() else resource.resource_path


## The file the row is saved in: the .tres it was loaded from (a sub-resource's owner file).
func owner_path(row: int) -> String:
	return rows[row].resource_path.get_slice("::", 0)


## The File column: the owner file's name, plus "(in <catalog file>)" for each scanned Catalog in another
## file that lists the entry. Rows from different files read apart; the page's tooltip has the full path.
func file_label(row: int) -> String:
	var own := owner_path(row)
	var label := own.get_file()
	for catalog: Resource in _owners.get(rows[row].get_instance_id(), []):
		var catalog_file := catalog.resource_path.get_slice("::", 0)
		if catalog_file != own and not catalog_file.is_empty():
			label += " (in %s)" % catalog_file.get_file()
	return label


## The raw value of a cell; null for an empty cost or scene column.
func cell_value(row: int, key: StringName) -> Variant:
	var column := _column(key)
	if column.is_empty():
		return null
	var resource := rows[row]
	if column.has("file"):
		return file_label(row)
	if column.has("component"):
		return _scene_values((resource as CatalogEntry).scene, column["component"]).get(column["property"])
	if column["format"] == Format.COST:
		return (resource as CatalogEntry).cost.get(column["resource_type"])
	return resource.get(column["property"])


## The text a cell shows, which set_cell parses back.
func cell_text(row: int, key: StringName) -> String:
	var column := _column(key)
	if column.is_empty():
		return ""
	var value: Variant = cell_value(row, key)
	if value == null:
		return ""
	match column["format"]:
		Format.FLOAT:
			return _number(value)
		Format.ENUM:
			var names := _hint_values(rows[row], column["property"])
			for name: String in names:
				if names[name] == value:
					return name
			return str(value)
		Format.FLAGS:
			return _flags_text(int(value), _hint_values(rows[row], column["property"]))
		Format.LIST:
			return ", ".join(PackedStringArray(Array(value).map(func(item: Variant) -> String: return str(item))))
		Format.KEY:
			return "" if int(value) == KEY_NONE else OS.get_keycode_string(int(value))
		Format.VECTOR2:
			var size: Vector2 = value
			return "%s x %s" % [_number(size.x), _number(size.y)]
	return str(value)


## The names an ENUM column accepts on `row` (the property's hint), in value order.
func enum_names(row: int, key: StringName) -> PackedStringArray:
	var column := _column(key)
	if column.is_empty():
		return PackedStringArray()
	return PackedStringArray(_hint_values(rows[row], column["property"]).keys())


## The CatalogEntry kinds, in value order (the kind filter).
static func kind_names() -> PackedStringArray:
	return PackedStringArray(CatalogEntry.Kind.keys().map(func(name: String) -> String: return name.capitalize()))


## Parses `text` for the cell and writes it as one undo action through `undo_redo` (an
## EditorUndoRedoManager in the editor, an UndoRedo in tests). False, with last_error, when the
## column is read-only or the text does not parse; an unchanged value is a success without an action.
func set_cell(row: int, key: StringName, text: String, undo_redo: Object) -> bool:
	last_error = ""
	var column := _column(key)
	if row < 0 or row >= rows.size() or column.is_empty():
		last_error = "no cell %s on row %d" % [key, row]
		return false
	if column.has("component"):
		last_error = "%s is read from the scene and is read-only here" % column["title"]
		return false
	if column.has("file"):
		last_error = "File is read-only"
		return false
	var parsed := _parse(rows[row], column, text.strip_edges())
	if parsed.has("error"):
		last_error = "%s: %s" % [column["title"], parsed["error"]]
		return false
	var resource := rows[row]
	var property: StringName = column["property"]
	var before: Variant = resource.get(property)
	var after: Variant = parsed["value"]
	if column["format"] == Format.COST:
		var cost: Dictionary = (before as Dictionary).duplicate()
		if after == null:
			cost.erase(column["resource_type"])
		else:
			cost[column["resource_type"]] = after
		after = cost
	if after == before:
		return true
	if before is Array or before is Dictionary:
		before = before.duplicate()
	undo_redo.create_action("Cohors data: set %s of %s" % [column["title"], row_label(row)])
	undo_redo.add_do_property(resource, property, after)
	undo_redo.add_undo_property(resource, property, before)
	undo_redo.commit_action()
	refresh()
	return true


## The CohorsValidation problems of `row`: for an entry, those of every scanned Catalog listing it, at
## every index it has there now (CohorsValidation.validate_catalog_entries, computed once per catalog
## until refresh()); for anything else, validate_resource. A catalog the scan skips (under addons/,
## say) adds nothing.
func problems(row: int) -> Array[Dictionary]:
	var resource := rows[row]
	if table_type != TableType.CATALOG_ENTRY:
		return CohorsValidation.validate_resource(resource)
	var results: Array[Dictionary] = []
	for catalog: Catalog in _owners.get(resource.get_instance_id(), []):
		var key := catalog.get_instance_id()
		if not _problem_cache.has(key):
			var indices := {}  # entry instance id -> its indices in the catalog now
			for index in catalog.entries.size():
				if catalog.entries[index] != null:
					var entry_id := catalog.entries[index].get_instance_id()
					if not indices.has(entry_id):
						indices[entry_id] = []
					indices[entry_id].append(index)
			_problem_cache[key] = {"results": CohorsValidation.validate_catalog_entries(catalog), "indices": indices}
		var cached: Dictionary = _problem_cache[key]
		for index: int in cached["indices"].get(resource.get_instance_id(), []):
			results.append_array(cached["results"][index])
	return results


## The row indices to show: those matching `filter` (a case-insensitive substring of any cell or the
## path) and, in a CatalogEntry table, `kind` (a CatalogEntry.Kind, or -1 for every kind), sorted by
## `sort_key` (none when empty). Ties keep scan order.
func view(filter := "", kind := -1, sort_key: StringName = &"", ascending := true) -> PackedInt32Array:
	var shown: Array[int] = []
	var needle := filter.strip_edges().to_lower()
	for row in rows.size():
		if kind >= 0 and table_type == TableType.CATALOG_ENTRY and (rows[row] as CatalogEntry).kind != kind:
			continue
		if not needle.is_empty() and not _row_text(row).contains(needle):
			continue
		shown.append(row)
	var column := _column(sort_key)
	if not column.is_empty():
		var keys := {}
		for row in shown:
			keys[row] = _sort_value(row, column)
		shown.sort_custom(func(a: int, b: int) -> bool:
			var order := _compare(keys[a], keys[b])
			if order == 0:
				return a < b
			return order < 0 if ascending else order > 0)
	return PackedInt32Array(shown)


## The stored values of the first node in `scene` whose script is, or extends, `script_path`, over
## that script's defaults; {} when no node has it. Instanced scenes are searched too. The scene is read
## from its SceneState and never instanced.
static func scene_component(scene: PackedScene, script_path: String) -> Dictionary:
	if scene == null:
		return {}
	return _component_in_state(scene.get_state(), script_path, 0)


# scene_component(), cached until refresh(): the filter reads every scene column of every row.
func _scene_values(scene: PackedScene, script_path: String) -> Dictionary:
	if scene == null:
		return {}
	var key := "%d:%s" % [scene.get_instance_id(), script_path]
	if not _scene_cache.has(key):
		_scene_cache[key] = scene_component(scene, script_path)
	return _scene_cache[key]


static func _component_in_state(state: SceneState, script_path: String, depth: int) -> Dictionary:
	if state == null or depth > _MAX_SCENE_DEPTH:
		return {}
	for node in state.get_node_count():
		var values := _node_values(state, node, depth)
		var script := values.get(&"script") as Script
		if _extends(script, script_path):
			var result := {}
			for property in script.get_script_property_list():
				if property["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE:
					result[StringName(property["name"])] = script.get_property_default_value(property["name"])
			result.merge(values, true)
			return result
	for node in state.get_node_count():
		var instance := state.get_node_instance(node)
		if instance != null:
			var found := _component_in_state(instance.get_state(), script_path, depth + 1)
			if not found.is_empty():
				return found
	return {}


# A node's properties in `state`, over those of the scene it instances.
static func _node_values(state: SceneState, node: int, depth: int) -> Dictionary:
	var values := {}
	var instance := state.get_node_instance(node)
	if instance != null and depth < _MAX_SCENE_DEPTH:
		values = _node_values(instance.get_state(), 0, depth + 1)
	for i in state.get_node_property_count(node):
		values[state.get_node_property_name(node, i)] = state.get_node_property_value(node, i)
	return values


static func _extends(script: Script, script_path: String) -> bool:
	while script != null:
		if script.resource_path == script_path:
			return true
		script = script.get_base_script()
	return false


static func _has_script(resource: Resource, script_path: String) -> bool:
	return _extends(resource.get_script() as Script, script_path)


# Adds `resource` if it is a row, records the entries of a Catalog, and walks the built-in
# sub-resources it stores (an external resource is a file of its own and is scanned as one).
func _collect(resource: Resource, seen: Dictionary) -> void:
	if resource == null or seen.has(resource.get_instance_id()):
		return
	seen[resource.get_instance_id()] = true
	if matches(table_type, resource):
		rows.append(resource)
	if resource is Catalog:
		_catalogs.append(resource)
		for entry in (resource as Catalog).entries:
			if entry != null:
				var id := entry.get_instance_id()
				if not _owners.has(id):
					_owners[id] = []
				if not resource in _owners[id]:
					_owners[id].append(resource)
	if resource is PackedScene or resource is Script:
		return
	for property in resource.get_property_list():
		if property["usage"] & PROPERTY_USAGE_STORAGE and property["type"] in [TYPE_OBJECT, TYPE_ARRAY, TYPE_DICTIONARY]:
			_collect_value(resource.get(property["name"]), seen)


func _collect_value(value: Variant, seen: Dictionary) -> void:
	if value is Resource:
		var path: String = value.resource_path
		if path.is_empty() or path.contains("::"):
			_collect(value, seen)
	elif value is Array:
		for item: Variant in value:
			_collect_value(item, seen)
	elif value is Dictionary:
		for item: Variant in value.values():
			_collect_value(item, seen)


func _column(key: StringName) -> Dictionary:
	for column in _columns:
		if column["key"] == key:
			return column
	return {}


# {"value": parsed} or {"error": why}. A COST value is the amount, or null to remove the type.
func _parse(resource: Resource, column: Dictionary, text: String) -> Dictionary:
	match column["format"]:
		Format.TEXT:
			return {"value": text}
		Format.NAME:
			return {"value": StringName(text)}
		Format.INT:
			return {"value": text.to_int()} if text.is_valid_int() else {"error": "'%s' is not a whole number" % text}
		Format.FLOAT:
			return {"value": text.to_float()} if text.is_valid_float() else {"error": "'%s' is not a number" % text}
		Format.COST:
			if text.is_empty():
				return {"value": null}
			if not text.is_valid_int() or text.to_int() < 0:
				return {"error": "'%s' is not an amount (a whole number, 0 or more; empty removes it)" % text}
			return {"value": text.to_int()}
		Format.ENUM:
			var names := _hint_values(resource, column["property"])
			for name: String in names:
				if name.to_lower() == text.to_lower():
					return {"value": names[name]}
			if text.is_valid_int() and text.to_int() in names.values():
				return {"value": text.to_int()}
			return {"error": "'%s' is not one of %s" % [text, ", ".join(PackedStringArray(names.keys()))]}
		Format.FLAGS:
			return _parse_flags(text, _hint_values(resource, column["property"]))
		Format.LIST:
			var list: Array[StringName] = []
			for part in text.split(",", false):
				if not part.strip_edges().is_empty():
					list.append(StringName(part.strip_edges()))
			return {"value": list}
		Format.KEY:
			if text.is_empty():
				return {"value": KEY_NONE}
			var key := OS.find_keycode_from_string(text)
			return {"value": key} if key != KEY_NONE else {"error": "'%s' is not a key" % text}
		Format.VECTOR2:
			var parts := text.replace("x", ",").split(",", false)
			if parts.size() != 2 or not parts[0].strip_edges().is_valid_float() or not parts[1].strip_edges().is_valid_float():
				return {"error": "'%s' is not a size (width x depth)" % text}
			return {"value": Vector2(parts[0].strip_edges().to_float(), parts[1].strip_edges().to_float())}
	return {"error": "unknown column format"}


static func _parse_flags(text: String, names: Dictionary) -> Dictionary:
	if text.to_lower() == "all":
		return {"value": ALL_LAYERS}
	var value := 0
	for part in text.split(",", false):
		var name := part.strip_edges()
		if name.is_empty() or name.to_lower() == "none":
			continue
		var found := false
		for known: String in names:
			if known.to_lower() == name.to_lower():
				value |= int(names[known])
				found = true
		if not found:
			return {"error": "'%s' is not one of all, none, %s" % [name, ", ".join(PackedStringArray(names.keys()))]}
	return {"value": value}


static func _flags_text(value: int, names: Dictionary) -> String:
	if (value & ALL_LAYERS) == ALL_LAYERS:
		return "all"
	var set_names := PackedStringArray()
	for name: String in names:
		if (value & int(names[name])) != 0:
			set_names.append(name)
	return ", ".join(set_names) if not set_names.is_empty() else "none"


# Name -> value from the enum or flags hint of `property` on `resource` ("A,B" or "A:1,B:4").
static func _hint_values(resource: Object, property: StringName) -> Dictionary:
	var values := {}
	for info in resource.get_property_list():
		if StringName(info["name"]) != property:
			continue
		var next := 0 if info["hint"] == PROPERTY_HINT_ENUM else 1
		for part: String in String(info["hint_string"]).split(",", false):
			var pieces := part.split(":")
			var value := pieces[1].to_int() if pieces.size() > 1 else next
			values[pieces[0].strip_edges()] = value
			next = value + 1 if info["hint"] == PROPERTY_HINT_ENUM else value * 2
		break
	return values


func _row_text(row: int) -> String:
	var parts := PackedStringArray([rows[row].resource_path])
	for column in _columns:
		parts.append(cell_text(row, column["key"]))
	return " ".join(parts).to_lower()


func _sort_value(row: int, column: Dictionary) -> Variant:
	match column["format"]:
		Format.INT, Format.FLOAT, Format.ENUM, Format.FLAGS, Format.COST:
			return cell_value(row, column["key"])
		Format.VECTOR2:
			var size: Vector2 = cell_value(row, column["key"])
			return size.x * size.y
	return cell_text(row, column["key"]).to_lower()


# Empty (null) sorts first; numbers by value; text naturally.
static func _compare(a: Variant, b: Variant) -> int:
	if a == null or b == null:
		return 0 if a == b else (-1 if a == null else 1)
	if a is String:
		return String(a).naturalnocasecmp_to(String(b))
	return 0 if a == b else (-1 if a < b else 1)


static func _number(value: float) -> String:
	return str(value) if value != int(value) else str(int(value))
