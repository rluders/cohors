extends RefCounted
## Test fixture (M0-05): a scenario whose tick fails after a few frames.

var _ticks := 0


func get_id() -> String:
	return "failing_fixture"


func get_dimension() -> String:
	return "none"


func get_unit_count() -> int:
	return 0


func setup(_root: Node, _seed: int) -> String:
	_ticks = 0
	return ""


func tick() -> String:
	_ticks += 1
	return "" if _ticks < 3 else "fixture failure on purpose"


func get_system_timings() -> Dictionary:
	return {}


func teardown() -> void:
	pass
