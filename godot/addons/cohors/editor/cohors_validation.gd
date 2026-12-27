@tool
class_name CohorsValidation
extends RefCounted
## One validation path for the editor and the headless command (M7-01). The inspector, the module
## graph, and validate_project.gd all call these functions, so a problem reads the same everywhere.
## It only reads the Resources the runtime uses: no second configuration system, and no scene is
## instantiated. Every result is a Dictionary {severity, source, message} (severity is a
## ModuleRegistry.Severity). Output order is deterministic.

## Directories skipped when scanning a project for resources and scenes.
const SKIPPED_DIRECTORIES: PackedStringArray = [".godot", ".git", "addons", "reports", "TestResults"]


## Problems of one Resource. Unsupported resources have none. A ModuleSpec is checked on its own;
## use validate_module_specs for the wiring between specs.
static func validate_resource(resource: Resource) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	if resource == null:
		return results
	var label := _label(resource)
	if resource is ModuleSpec:
		var spec := resource as ModuleSpec
		if spec.id.is_empty():
			results.append(_result(ModuleRegistry.Severity.ERROR, label, "module spec has no id"))
		if not spec.backends.is_empty() and not spec.backend.is_empty() and not spec.backend in spec.backends:
			results.append(_result(ModuleRegistry.Severity.ERROR, label, "module '%s' selects unknown backend '%s'" % [spec.id, spec.backend]))
		if not spec.backends.is_empty() and spec.backend.is_empty():
			results.append(_result(ModuleRegistry.Severity.WARNING, label, "module '%s' has backends %s but selects none" % [spec.id, spec.backends]))
	elif resource is NavigationProfile or resource is MovementProfile:
		for message in resource.get_warnings():
			results.append(_result(ModuleRegistry.Severity.ERROR, label, message))
	elif resource is FormationLayout:
		if not _formation_available():
			results.append(_result(ModuleRegistry.Severity.WARNING, label, "formation layout not checked: the .NET build is unavailable"))
		else:
			for message in (resource as FormationLayout).get_warnings():
				results.append(_result(ModuleRegistry.Severity.ERROR, label, message))
	elif resource is Catalog:
		for message in (resource as Catalog).get_warnings():
			results.append(_result(ModuleRegistry.Severity.ERROR, label, message))
	elif resource is MapDefinition:
		if not MapDefinition.can_check_grids():
			results.append(_result(ModuleRegistry.Severity.WARNING, label, "map grids not checked: the .NET build is unavailable"))
		for message in (resource as MapDefinition).get_warnings():
			results.append(_result(ModuleRegistry.Severity.ERROR, label, message))
	elif resource is MatchSetup:
		for message in (resource as MatchSetup).get_warnings():
			results.append(_result(ModuleRegistry.Severity.ERROR, label, message))
	return results


## Problems of entries[index] of `catalog` (Catalog.get_entry_warnings), the same messages
## validate_resource(catalog) reports for that entry, with the catalog as their source. The data table
## (#411) shows them on the entry's row.
static func validate_catalog_entry(catalog: Catalog, index: int) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	if catalog == null:
		return results
	var label := _label(catalog)
	for message in catalog.get_entry_warnings(index):
		results.append(_result(ModuleRegistry.Severity.ERROR, label, message))
	return results


## validate_catalog_entry for every entry of `catalog`, in entry order, from one pass
## (Catalog.get_all_entry_warnings): an Array of Array[Dictionary].
static func validate_catalog_entries(catalog: Catalog) -> Array:
	var all: Array = []
	if catalog == null:
		return all
	var label := _label(catalog)
	for messages in catalog.get_all_entry_warnings():
		var results: Array[Dictionary] = []
		for message in messages:
			results.append(_result(ModuleRegistry.Severity.ERROR, label, message))
		all.append(results)
	return all


## Problems of a set of specs registered together: duplicates, null or id-less specs, missing
## dependencies, cycles, disabled dependencies, unknown backends, and required backends that are
## without a backend. The registry's own messages are reused verbatim.
static func validate_module_specs(specs: Array) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	var registry := ModuleRegistry.new()
	registry._quiet = true
	for spec: ModuleSpec in specs:
		registry.register(spec)
	for message in registry._rejections:
		results.append(_result(ModuleRegistry.Severity.ERROR, "modules", message))
	for problem in registry.validate():
		results.append(_result(problem["severity"], "modules", problem["message"]))
	results.append_array(_disabled_backend_problems(registry))
	registry.free()
	return results


## An enabled module that lists backends must select one. (A disabled dependency is already reported
## by the registry: "enabled but depends on disabled module".)
static func _disabled_backend_problems(registry: ModuleRegistry) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	for module_id in registry.module_ids():
		var spec := registry.get_spec(module_id)
		if spec.enabled and not spec.backends.is_empty() and spec.backend.is_empty():
			results.append(_result(ModuleRegistry.Severity.ERROR, "modules", "module '%s' requires a backend (one of %s) but none is selected" % [module_id, spec.backends]))
	return results


static func has_errors(results: Array[Dictionary]) -> bool:
	return results.any(func(result: Dictionary) -> bool: return result["severity"] == ModuleRegistry.Severity.ERROR)


## "error: [source] message" or "warning: [source] message".
static func format(result: Dictionary) -> String:
	var label := "error" if result["severity"] == ModuleRegistry.Severity.ERROR else "warning"
	return "%s: [%s] %s" % [label, result["source"], result["message"]]


## Messages only, for _get_configuration_warnings and inspector labels.
static func messages(results: Array[Dictionary]) -> PackedStringArray:
	var list := PackedStringArray()
	for result in results:
		list.append(result["message"])
	return list


## Sorted res:// paths of every .tres/.res under `root` (skipping SKIPPED_DIRECTORIES) that loads as
## a supported Resource.
static func find_resource_paths(root := "res://") -> PackedStringArray:
	var paths := PackedStringArray()
	_scan(root, paths)
	paths.sort()
	return paths


## Loads and validates every supported Resource at `paths`, plus the specs among them as a set.
## `extra_specs` (the built-in modules, normally) join the set. Unloadable or unsupported paths are
## errors.
static func validate_paths(paths: PackedStringArray, extra_specs: Array = []) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	var specs: Array = extra_specs.duplicate()
	for path in paths:
		var resource := load(path) as Resource
		if resource == null or not is_supported(resource):
			results.append(_result(ModuleRegistry.Severity.ERROR, path, "%s is not a supported Cohors resource" % path))
			continue
		results.append_array(validate_resource(resource).map(func(result: Dictionary) -> Dictionary:
			result["source"] = path
			return result))
		if resource is ModuleSpec:
			specs.append(resource)
	results.append_array(validate_module_specs(specs))
	return results


## Sorted res:// paths of every .tscn under `root`, skipping SKIPPED_DIRECTORIES (so addon prefabs, which
## are wired where they are instanced, are left out).
static func find_scene_paths(root := "res://") -> PackedStringArray:
	return find_files(root, ["tscn"])


## Sorted paths of every file under `root` with one of `extensions`, skipping SKIPPED_DIRECTORIES: the
## walk of find_resource_paths and find_scene_paths, without loading anything.
static func find_files(root: String, extensions: PackedStringArray) -> PackedStringArray:
	var paths := PackedStringArray()
	_scan_files(root, extensions, paths)
	paths.sort()
	return paths


## The configuration warnings of every node of the scene at `path` (#398): what the scene tree shows
## as a warning icon in the editor. The scene is instantiated but never enters the tree, so no _ready
## runs. Each warning is an ERROR (a wiring mistake CI fails on) whose source is "path:NodePath".
## An unloadable scene is an error too.
static func validate_scene(path: String) -> Array[Dictionary]:
	var scene := load(path) as PackedScene
	if scene == null:
		return [_result(ModuleRegistry.Severity.ERROR, path, "%s is not a loadable scene" % path)]
	var root := scene.instantiate()
	if root == null:
		return [_result(ModuleRegistry.Severity.ERROR, path, "%s cannot be instantiated" % path)]
	var results := validate_nodes(root)
	for result in results:
		result["source"] = "%s:%s" % [path, result["source"]]
	_free_scene(root)
	return results


## The configuration warnings of `root` and every node below it, in tree order. Each result's source is
## the node's path relative to `root` ("." for the root).
static func validate_nodes(root: Node) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	for node: Node in [root] + root.find_children("*", "", true, false):
		if not node.has_method("_get_configuration_warnings"):
			continue
		var node_path := String(root.get_path_to(node))
		for message: String in node.call("_get_configuration_warnings"):
			results.append(_result(ModuleRegistry.Severity.ERROR, node_path, message))
	return results


static func is_supported(resource: Resource) -> bool:
	return resource is ModuleSpec or resource is NavigationProfile or resource is FormationLayout or resource is MovementProfile or resource is Catalog or resource is MapDefinition or resource is MatchSetup


static func _scan(directory: String, paths: PackedStringArray) -> void:
	var dir := DirAccess.open(directory)
	if dir == null:
		return
	var names := dir.get_files()
	var subdirs := dir.get_directories()
	for file_name in names:
		if file_name.get_extension() in ["tres", "res"]:
			var path := directory.path_join(file_name)
			var resource := load(path) as Resource
			if resource != null and is_supported(resource):
				paths.append(path)
	for subdir in subdirs:
		if not subdir in SKIPPED_DIRECTORIES:
			_scan(directory.path_join(subdir), paths)


# Frees `root` and the parentless nodes its scripts hold in variables: nodes a script makes in an
# initializer (`var _label := Label.new()`) and adds in _ready, which never ran here.
static func _free_scene(root: Node) -> void:
	var held: Array[Node] = []
	for node: Node in [root] + root.find_children("*", "", true, false):
		for property: Dictionary in node.get_property_list():
			if property["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE == 0 or property["type"] != TYPE_OBJECT:
				continue
			var value: Variant = node.get(property["name"])
			if value is Node and is_instance_valid(value) and value.get_parent() == null and value != root and not value in held:
				held.append(value)
	root.free()
	for node in held:
		if is_instance_valid(node):
			node.free()


static func _scan_files(directory: String, extensions: PackedStringArray, paths: PackedStringArray) -> void:
	var dir := DirAccess.open(directory)
	if dir == null:
		return
	for file_name in dir.get_files():
		if file_name.get_extension() in extensions:
			paths.append(directory.path_join(file_name))
	for subdir in dir.get_directories():
		if not subdir in SKIPPED_DIRECTORIES:
			_scan_files(directory.path_join(subdir), extensions, paths)


## True when the C# slot generator can run (a .NET editor with the project built).
static func _formation_available() -> bool:
	if not ResourceLoader.exists(FormationLayout.GENERATOR):
		return false
	var script := load(FormationLayout.GENERATOR) as Script
	return script != null and script.can_instantiate()


static func _label(resource: Resource) -> String:
	if not resource.resource_path.is_empty():
		return resource.resource_path
	return resource.get_class()


static func _result(severity: ModuleRegistry.Severity, source: String, message: String) -> Dictionary:
	return {"severity": severity, "source": source, "message": message}
