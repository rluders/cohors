extends ReferenceScenario
## Legacy 3D reference workload (M0.5-01): the demo Soldier units with NavigationAgent3D and the
## current UnitEntity movement code. This is the baseline of the existing addon.
##
## godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
##     --scenario reference_3d --units 100 [--seed N] [--run-index N]


func get_id() -> String:
	return "reference_3d"


func get_dimension() -> String:
	return "3d"


func get_workload_kind() -> String:
	return "legacy_3d"


func get_map_scene() -> String:
	return "res://benchmarks/scenarios/3d/reference_map_3d.tscn"


func get_unit_scene() -> String:
	return "res://demo/common/scenes/entities/units/soldier.tscn"
