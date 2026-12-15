extends RefCounted
## Fixture (M0.5-02): a scenario whose simulation runs in engine steps. It reports two steps per frame
## through drain_tick_samples(), an Array system timing, and a load time.


func get_id() -> String:
	return "engine_tick_fixture"


func get_dimension() -> String:
	return "none"


func get_unit_count() -> int:
	return 0


func setup(_root: Node, _seed: int) -> String:
	return ""


func tick() -> String:
	return ""


func get_system_timings() -> Dictionary:
	return {"stepwise": [1000, 3000], "framewise": 500}


func drain_tick_samples() -> Array:
	return [2000, 4000]


func get_load_ms() -> float:
	return 12.5


func teardown() -> void:
	pass
