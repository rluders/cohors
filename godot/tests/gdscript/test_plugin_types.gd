extends GdUnitTestSuite
## #394: plugin_types.gd lists the public Cohors nodes and Resources for the Create Node dialog and the
## inspector's "New ..." menu. Every row's script exists, declares the row's class name, a Cohors icon, and a
## class description; every icon is a 16 px glyph readable on the light and dark editor themes; and every
## Node or Resource class of the addon is either listed or named in UNLISTED.

const PluginTypes := preload("res://addons/cohors/plugin_types.gd")
const PluginTypeRegistrar := preload("res://addons/cohors/plugin_type_registrar.gd")
const ADDON := "res://addons/cohors/"
const ICONS := "res://addons/cohors/icons/"
## Tree backgrounds of the editor's light theme and of the default dark theme's base colour.
const THEME_BACKGROUNDS: Array[Color] = [Color("#f2f2f2"), Color("#363d4a")]
## WCAG 2 minimum contrast for graphical objects.
const MIN_CONTRAST := 3.0


func _rows() -> Array[Dictionary]:
	return PluginTypes.TYPES


func _global_classes() -> Dictionary:
	var by_name := {}
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		by_name[String(entry["class"])] = entry
	return by_name


func _native_base(class_entry: Dictionary, classes: Dictionary) -> String:
	var base := String(class_entry["base"])
	while classes.has(base):
		base = String(classes[base]["base"])
	return base


func test_the_table_lists_nodes_and_resources() -> void:
	var bases: Array = _rows().map(func(row: Dictionary) -> String: return row["base"])
	assert_int(_rows().size()).is_greater(0)
	assert_bool(bases.any(func(base: String) -> bool: return ClassDB.is_parent_class(base, "Node"))).is_true()
	assert_bool(bases.has("Resource")).is_true()


func test_every_row_is_valid() -> void:
	for row: Dictionary in _rows():
		assert_str(PluginTypeRegistrar.validate_row(row)).is_empty()


func test_every_row_names_its_scripts_global_class_and_base() -> void:
	for row: Dictionary in _rows():
		var script: Script = load(row["script"])
		assert_str(String(script.get_global_name())).override_failure_message(
			"%s: the script's global class is '%s'" % [row["name"], script.get_global_name()]).is_equal(row["name"])
		assert_str(String(script.get_instance_base_type())).override_failure_message(
			"%s: the built-in base is '%s'" % [row["name"], script.get_instance_base_type()]).is_equal(row["base"])


## The class cache records the icon the script itself declares (@icon / [Icon]), which is what Create Node
## and the "New ..." menu show; without one the row gets its built-in base's icon.
func test_every_row_script_declares_a_cohors_icon() -> void:
	var classes := _global_classes()
	for row: Dictionary in _rows():
		var icon := _icon_of(row, classes)
		assert_bool(icon.begins_with(ICONS) and icon.ends_with(".svg")).override_failure_message(
			"%s: the script declares icon '%s', not an SVG under %s" % [row["name"], icon, ICONS]).is_true()
		assert_bool(FileAccess.file_exists(icon)).override_failure_message("%s: icon '%s' is missing" % [row["name"], icon]).is_true()
		assert_object(load(icon) as Texture2D).override_failure_message("%s: icon '%s' is not a Texture2D" % [row["name"], icon]).is_not_null()


func _icon_of(row: Dictionary, classes: Dictionary) -> String:
	return String(classes[row["name"]]["icon"]) if classes.has(row["name"]) else ""


func test_every_row_script_has_a_class_description() -> void:
	for row: Dictionary in _rows():
		var path: String = row["script"]
		var source := FileAccess.get_file_as_string(path)
		var described := _gdscript_has_class_doc(source) if path.ends_with(".gd") else _csharp_has_class_doc(source, row["name"])
		assert_bool(described).override_failure_message("%s: no class description in %s" % [row["name"], path]).is_true()


## The editor's Help reads a GDScript class description from the `##` block right after the header lines
## (annotations, extends, class_name).
func _gdscript_has_class_doc(source: String) -> bool:
	for line in source.split("\n"):
		if line.begins_with("@") or line.begins_with("extends ") or line.begins_with("class_name "):
			continue
		return line.begins_with("##") and line.substr(2).strip_edges() != ""
	return false


## Godot's Help does not render C# docs; the C# equivalent is the `/// <summary>` right above the attributes.
func _csharp_has_class_doc(source: String, type_name: String) -> bool:
	var lines := source.split("\n")
	for index in lines.size():
		if lines[index].contains("partial class %s " % type_name) or lines[index].ends_with("partial class %s" % type_name):
			var above := index - 1
			while above >= 0 and lines[above].strip_edges().begins_with("["):
				above -= 1
			return above >= 0 and lines[above].strip_edges().begins_with("///") and lines[above].strip_edges().ends_with("</summary>")
	return false


func test_every_addon_node_and_resource_class_is_listed_or_unlisted() -> void:
	var classes := _global_classes()
	var listed: Array = _rows().map(func(row: Dictionary) -> String: return row["name"])
	for class_name_: String in classes:
		var entry: Dictionary = classes[class_name_]
		if not String(entry["path"]).begins_with(ADDON):
			continue
		var native := _native_base(entry, classes)
		if not (ClassDB.is_parent_class(native, "Node") or ClassDB.is_parent_class(native, "Resource")):
			continue
		assert_bool(listed.has(class_name_) or PluginTypes.UNLISTED.has(class_name_)).override_failure_message(
			"%s (%s) is neither a row of plugin_types.gd nor in UNLISTED" % [class_name_, entry["path"]]).is_true()
	for unlisted in PluginTypes.UNLISTED:
		assert_bool(classes.has(unlisted)).override_failure_message("UNLISTED names '%s', which is no global class" % unlisted).is_true()
		assert_bool(listed.has(unlisted)).override_failure_message("'%s' is both listed and unlisted" % unlisted).is_false()


func test_every_icon_is_used_by_a_row() -> void:
	var classes := _global_classes()
	var used: Array = _rows().map(func(row: Dictionary) -> String: return _icon_of(row, classes))
	for file in DirAccess.get_files_at(ICONS):
		if file.ends_with(".svg"):
			assert_bool(used.has(ICONS + file)).override_failure_message("icons/%s is used by no row" % file).is_true()


func test_icons_are_16_px_and_readable_on_light_and_dark_themes() -> void:
	var colour := RegEx.create_from_string("(?:fill|stroke)=\"([^\"]*)\"")
	for file in DirAccess.get_files_at(ICONS):
		if not file.ends_with(".svg"):
			continue
		var svg := FileAccess.get_file_as_string(ICONS + file)
		assert_bool(svg.contains("width=\"16\" height=\"16\" viewBox=\"0 0 16 16\"")).override_failure_message("icons/%s is not 16 px" % file).is_true()
		assert_bool(svg.contains("opacity")).override_failure_message("icons/%s uses opacity" % file).is_false()
		var colours := colour.search_all(svg)
		assert_int(colours.size()).override_failure_message("icons/%s sets no colour" % file).is_greater(0)
		for found in colours:
			var value := found.get_string(1)
			if value == "none":
				continue
			assert_bool(Color.html_is_valid(value)).override_failure_message("icons/%s: colour '%s'" % [file, value]).is_true()
			for background in THEME_BACKGROUNDS:
				var ratio := _contrast(Color.html(value), background)
				assert_float(ratio).override_failure_message(
					"icons/%s: %s on %s has contrast %.2f" % [file, value, background.to_html(false), ratio]).is_greater_equal(MIN_CONTRAST)


func _contrast(a: Color, b: Color) -> float:
	var la := _luminance(a)
	var lb := _luminance(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func _luminance(c: Color) -> float:
	var linear := c.srgb_to_linear()
	return 0.2126 * linear.r + 0.7152 * linear.g + 0.0722 * linear.b
