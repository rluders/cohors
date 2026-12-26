extends SceneTree
## Headless Cohors validation (C-21, M7-01): the same CohorsValidation the editor shows. Loads the
## built-in module specs and every supported Resource (ModuleSpec, NavigationProfile, FormationLayout,
## MovementProfile, Catalog, MapDefinition, MatchSetup) under res:// (or the res:// paths given after
## `--`), prints the module graph and every problem, and exits 1 when any is an error. A MapDefinition is
## checked against its navigation grids (starts, reachability, resource spawns) and, when it names one,
## its scene's saved start markers. Never instantiates a scene.
##
## It also runs the project setup checks of "Cohors: Set up project..." (#395, CohorsProjectSetup): a
## missing Cohors input action, a recommended setting still at the engine default, and an unbuilt or
## missing C# project are warnings, or errors with `--require-setup`. It never changes the project.
##
##   godot --headless --path godot --script res://addons/cohors/editor/validate_project.gd -- [--require-setup] [res://a.tres ...]

const REQUIRE_SETUP := "--require-setup"


func _initialize() -> void:
	var args := PackedStringArray(OS.get_cmdline_user_args())
	var require_setup := REQUIRE_SETUP in args
	var paths := PackedStringArray()
	for arg in args:
		if arg != REQUIRE_SETUP:
			paths.append(arg)
	if paths.is_empty():
		paths = CohorsValidation.find_resource_paths()
	var specs: Array = BuiltinModules.specs()
	var results := CohorsValidation.validate_paths(paths, specs)
	results.append_array(CohorsProjectSetup.new().problems(require_setup))
	for path in paths:
		var spec := load(path) as ModuleSpec
		if spec != null:
			specs.append(spec)
	print(ModuleGraphModel.to_text(specs, false))
	for result in results:
		print(CohorsValidation.format(result))
	var failed := CohorsValidation.has_errors(results)
	print("validate_project: %d resources, %d problems -> %s" % [paths.size(), results.size(), "FAILED" if failed else "ok"])
	quit(1 if failed else 0)

