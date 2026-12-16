extends RefCounted
## SoA entity storage benchmark (M4-02): the C# EntityStorage at 1,000, 5,000, and 10,000 units. Each
## tick, per unit count, one batch integration over every live unit (integrate_nNNNN, usec). The
## manifest reports the storage capacity and memory estimate per unit count, and the budget check at
## 10,000 units (25 % simulation-storage allowance of the 2 GB 10k memory budget, plan/10). Local only.

const BENCHMARK := "res://addons/cohors/dotnet/Simulation/EntityStorageBenchmark.cs"
const UNIT_COUNTS: Array[int] = [1000, 5000, 10000]
## plan/10: 2 GB memory high-water at 10k, simulation storage allowance 25 %.
const BUDGET_BYTES_AT_10K := 2 * 1024 * 1024 * 1024 / 4
const DT := 1.0 / 30.0

var _storages := {}
var _timings := {}
var _manifest := {}


func get_id() -> String:
	return "entity_storage"


func get_dimension() -> String:
	return "none"


func get_unit_count() -> int:
	return UNIT_COUNTS[-1]


func setup(_root: Node, _seed: int) -> String:
	_manifest = {}
	for count in UNIT_COUNTS:
		var storage: RefCounted = load(BENCHMARK).new()
		if storage.populate(count) != count:
			return "entity storage rejected the %d-unit workload" % count
		_storages[count] = storage
	return ""


func tick() -> String:
	_timings = {}
	for count in UNIT_COUNTS:
		var started := Time.get_ticks_usec()
		var visited: int = _storages[count].integrate(DT)
		_timings["integrate_n%05d" % count] = Time.get_ticks_usec() - started
		if visited != count:
			return "integrate visited %d of %d units" % [visited, count]
	return ""


func get_system_timings() -> Dictionary:
	return _timings


## The harness reads the manifest after teardown, so teardown captures it.
func get_manifest() -> Dictionary:
	return _manifest if not _manifest.is_empty() else _build_manifest()


func _build_manifest() -> Dictionary:
	var capacity := {}
	var memory := {}
	for count: int in _storages:
		var stats: Dictionary = _storages[count].get_stats()
		capacity["n%05d" % count] = stats["capacity"]
		memory["n%05d" % count] = stats["memory_bytes"]
	var at_10k: int = memory.get("n10000", 0)
	return {"unit_counts": UNIT_COUNTS, "storage_capacity": capacity, "storage_memory_bytes": memory,
		"budget_bytes_at_10k": BUDGET_BYTES_AT_10K, "within_budget_at_10k": at_10k > 0 and at_10k <= BUDGET_BYTES_AT_10K,
		"note": "storage_memory_bytes is EntityStorage.EstimatedBytes at the retained capacity (component arrays plus allocator)"}


func teardown() -> void:
	_manifest = _build_manifest()
	_storages.clear()
