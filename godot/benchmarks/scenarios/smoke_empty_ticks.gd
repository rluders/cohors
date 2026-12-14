extends RefCounted
## Smoke scenario (M0-05): fixed-step ticks that only fold a seeded random value into a checksum.
## Proves the harness pipeline; its numbers measure harness overhead, not the framework.

var _rng := RandomNumberGenerator.new()
var _checksum := 0
var _last_step_usec := 0


func get_id() -> String:
	return "smoke_empty_ticks"


func get_dimension() -> String:
	return "none"


func get_unit_count() -> int:
	return 0


func setup(_root: Node, seed: int) -> String:
	_rng.seed = seed
	_checksum = 0
	return ""


func tick() -> String:
	var start := Time.get_ticks_usec()
	_checksum = (_checksum * 31 + _rng.randi()) & 0x7fffffff
	_last_step_usec = Time.get_ticks_usec() - start
	return ""


func get_system_timings() -> Dictionary:
	return {"checksum_step": _last_step_usec}


func teardown() -> void:
	_checksum = 0
