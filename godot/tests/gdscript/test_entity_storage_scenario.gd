extends GdUnitTestSuite
## M4-02: the entity_storage benchmark scenario publishes capacity and memory at 10,000 units.


func test_benchmark_scenario_reports_capacity_and_memory_within_budget() -> void:
	var scenario: Object = load("res://benchmarks/scenarios/entity_storage.gd").new()
	assert_array(BenchmarkScenarioContract.missing_methods(scenario)).is_empty()
	assert_str(scenario.get_id()).is_equal("entity_storage")
	var root: Node = auto_free(Node.new())
	add_child(root)
	assert_str(scenario.setup(root, 7)).is_empty()
	assert_str(scenario.tick()).is_empty()
	var timings: Dictionary = scenario.get_system_timings()
	for count in [1000, 5000, 10000]:
		assert_bool(timings.has("integrate_n%05d" % count)).is_true()
	scenario.teardown()
	var manifest: Dictionary = scenario.get_manifest()
	assert_int(manifest["storage_capacity"]["n10000"]).is_greater_equal(10000)
	assert_int(manifest["storage_memory_bytes"]["n10000"]).is_greater(manifest["storage_memory_bytes"]["n01000"])
	assert_bool(manifest["within_budget_at_10k"]).is_true()
