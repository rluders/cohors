extends CrowdScenario
## The 2D choke-point crowd (M3-09): 1,000 units by default through one gap; see CrowdScenario and
## docs/performance/crowd/README.md.
##
## godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
##     --scenario crowd_2d --seed 1 --warmup 0 --frames 1500 [--units N] [--steering managed]


func get_id() -> String:
	return "crowd_2d"


func get_dimension() -> String:
	return "2d"
