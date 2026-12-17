class_name SimulationSnapshot
extends RefCounted
## Read handle of one simulation snapshot: packed copies, one entry per unit in creation order.
## Built in GDScript from the driver's plain data so no C# RefCounted is created per call (#207).

var _tick: int = 0
var _ids := PackedInt64Array()
var _positions := PackedVector2Array()
var _velocities := PackedVector2Array()


static func from_data(data: Dictionary) -> SimulationSnapshot:
	var snapshot := SimulationSnapshot.new()
	snapshot._tick = data.get("tick", 0)
	snapshot._ids = data.get("ids", PackedInt64Array())
	snapshot._positions = data.get("positions", PackedVector2Array())
	snapshot._velocities = data.get("velocities", PackedVector2Array())
	return snapshot


func get_tick() -> int:
	return _tick


func get_count() -> int:
	return _ids.size()


func get_ids() -> PackedInt64Array:
	return _ids


func get_positions() -> PackedVector2Array:
	return _positions


func get_velocities() -> PackedVector2Array:
	return _velocities
