# meta-name: Cohors game module
# meta-description: A ModuleSpec for a game module: what it consumes, emits and depends on (C-05).
# meta-default: true
@tool
extends ModuleSpec
## Save a resource with this script and add it to a ModuleRegistry's `specs`. The registry and the
## Cohors Modules panel check its dependencies and backends; validate_project.gd does the same in CI.


func _init() -> void:
	if id.is_empty():
		id = &"my_module"
		display_name = "My module"
		description = "What this module does."
		dependencies = [&"command"]
		inputs = [GameEvents.ORDER_ISSUED]
		outputs = []
