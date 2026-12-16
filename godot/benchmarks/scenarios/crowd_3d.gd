extends CrowdScenario
## The 3D choke-point crowd (M3-09): 1,000 units by default through one gap; see CrowdScenario and
## docs/performance/crowd/README.md.
##
## godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
##     --scenario crowd_3d --seed 1 --warmup 0 --frames 1500 [--units N] [--steering managed]


func get_id() -> String:
	return "crowd_3d"


func get_dimension() -> String:
	return "3d"
