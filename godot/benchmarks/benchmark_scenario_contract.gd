class_name BenchmarkScenarioContract
extends RefCounted
## IBenchmarkScenario (C-20, M0-05): what the benchmark harness calls on a scenario.
##
## A method set, not a base class, so GDScript, C#, and native-backed scenarios can all conform.
##   get_id() -> String                    stable scenario ID, e.g. "smoke_empty_ticks"
##   get_dimension() -> String             "2d", "3d", or "none"
##   get_unit_count() -> int               simulated units (0 for synthetic scenarios)
##   setup(root: Node, seed: int) -> String
##                                         build the scenario under root; "" on success, else the error
##   tick() -> String                      advance the simulation one fixed step; "" or the error
##   get_system_timings() -> Dictionary    {system name: usec spent in the last tick}; may be empty
##   teardown() -> void                    free everything setup created
## The harness times tick() itself (simulation) and the interval between engine frames (frame);
## the two are reported separately and never summed.

const METHODS: Array[String] = [
	"get_id",
	"get_dimension",
	"get_unit_count",
	"setup",
	"tick",
	"get_system_timings",
	"teardown",
]
const DIMENSIONS: Array[String] = ["2d", "3d", "none"]


static func missing_methods(scenario: Object) -> PackedStringArray:
	var missing: PackedStringArray = []
	for method in METHODS:
		if scenario == null or not scenario.has_method(method):
			missing.append(method)
	return missing
