extends SceneTree
## Headless module validation (M1-05). Registers the built-in module specs plus any ModuleSpec
## resources passed after `--`, prints every problem, and exits 1 when any is an error.
##
##   godot --headless --path godot --script res://addons/cohors/core/modules/validate_modules.gd -- [res://my_module.tres ...]


func _initialize() -> void:
	var registry := ModuleRegistry.new()
	for spec in BuiltinModules.specs():
		registry.register(spec)
	var failed := not registry._rejections.is_empty()
	for path in OS.get_cmdline_user_args():
		var spec := load(path) as ModuleSpec
		if spec == null:
			printerr("validate_modules: %s is not a ModuleSpec" % path)
			failed = true
		elif not registry.register(spec):
			failed = true
	var problems := registry.validate()
	for problem in problems:
		var label := "error" if problem["severity"] == ModuleRegistry.Severity.ERROR else "warning"
		print("%s: %s" % [label, problem["message"]])
	failed = failed or ModuleRegistry.has_errors(problems)
	print("validate_modules: %d modules, %d active, %d problems -> %s" % [
		registry.module_ids().size(), registry.active_ids().size(), problems.size(), "FAILED" if failed else "ok"])
	registry.free()
	quit(1 if failed else 0)
