class_name CombatFxFog
extends RefCounted
## The fog rule of the combat presenters (CombatFxCore, BattlefieldMarksCore), in one place. An effect sits
## on the vision cell under its position (x and z of a simulation position, `vision.grid_cell_size` per
## cell). It belongs to a team; the local team is `vision.observing_team`. Every check is one O(1)
## VisionGrid lookup. Without a vision manager, or before its backend exists, everything shows.


## True when the local team sees the cell under `at`, or when the effect is its own (`team`).
static func is_seen(vision: VisionManager, team: int, at: Vector3) -> bool:
	if vision == null:
		return true
	var grid := vision.get_vision_grid()
	if grid == null or team == vision.observing_team:
		return true
	return grid.is_visible(vision.observing_team, cell_of(vision, at))


## True when the local team has explored the cell under `at` (seen now or before), or when the effect is
## its own.
static func is_explored(vision: VisionManager, team: int, at: Vector3) -> bool:
	if vision == null:
		return true
	var grid := vision.get_vision_grid()
	if grid == null or team == vision.observing_team:
		return true
	return grid.is_explored(vision.observing_team, cell_of(vision, at))


## The vision cell under a simulation position.
static func cell_of(vision: VisionManager, at: Vector3) -> Vector2i:
	var size := vision.grid_cell_size
	return Vector2i(floori(at.x / size), floori(at.z / size))
