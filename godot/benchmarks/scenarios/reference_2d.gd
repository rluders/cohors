extends ReferenceScenario
## Synthetic 2D reference workload (M0.5-01): the benchmark-only ReferenceActor2D, which mirrors the
## legacy movement math on NavigationAgent2D. It estimates 2D cost; it does not measure production 2D
## movement, which M3 adds.
##
## godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
##     --scenario reference_2d --units 100 [--seed N] [--run-index N]


func get_id() -> String:
	return "reference_2d"


func get_dimension() -> String:
	return "2d"


func get_workload_kind() -> String:
	return "synthetic_2d"


func get_map_scene() -> String:
	return "res://benchmarks/scenarios/2d/reference_map_2d.tscn"


func get_unit_scene() -> String:
	return "res://benchmarks/scenarios/2d/reference_actor_2d.tscn"
