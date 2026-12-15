extends GdUnitTestSuite
## M2-06: the grid_pathfinding benchmark scenario conforms to C-20 and produces timings. This checks
## correctness only; the benchmark itself runs locally, never on CI.

const SCENARIO := "res://benchmarks/scenarios/grid_pathfinding.gd"


func test_scenario_conforms_and_reports_query_timings() -> void:
	var scenario: Object = load(SCENARIO).new()
	assert_array(BenchmarkScenarioContract.missing_methods(scenario)).is_empty()
	var root: Node = auto_free(Node.new())
	add_child(root)
	assert_str(scenario.setup(root, 7)).is_empty()
	assert_str(scenario.tick()).is_empty()
	var timings: Dictionary = scenario.get_system_timings()
	assert_int(timings["astar_query"].size()).is_equal(8)
	assert_int(timings["dijkstra_query"].size()).is_equal(8)
	for i in 8:
		assert_int(timings["astar_expanded"][i]).is_less_equal(timings["dijkstra_expanded"][i])
	scenario.teardown()


func test_flow_field_scenario_conforms_and_reports_every_group_size() -> void:
	var scenario: Object = load("res://benchmarks/scenarios/flow_field_vs_astar.gd").new()
	assert_array(BenchmarkScenarioContract.missing_methods(scenario)).is_empty()
	assert_str(scenario.get_id()).is_equal("flow_field_vs_astar")
	var root: Node = auto_free(Node.new())
	add_child(root)
	assert_str(scenario.setup(root, 3)).is_empty()
	assert_str(scenario.tick()).is_empty()
	var timings: Dictionary = scenario.get_system_timings()
	for size in [1, 2, 4, 8, 16, 32, 64]:
		assert_bool(timings.has("astar_n%03d" % size)).is_true()
		assert_bool(timings.has("flow_n%03d" % size)).is_true()
	scenario.teardown()
