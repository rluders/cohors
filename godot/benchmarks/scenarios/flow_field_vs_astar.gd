extends "res://benchmarks/scenarios/grid_pathfinding.gd"
## Flow field versus individual A* (M2-07, C-20 shape): on the grid_pathfinding map, each tick picks
## one goal and, for each group size N, times N A* queries against one cold flow-field build plus
## one batched sample of N positions. Systems: astar_nNNN and flow_nNNN in ms per group. The
## crossover is the smallest N where flow_nNNN is below astar_nNNN. Local only; never on CI.

const GROUP_SIZES: Array[int] = [1, 2, 4, 8, 16, 32, 64]


func get_id() -> String:
	return "flow_field_vs_astar"


func tick() -> String:
	var goal := _walkable[_rng.randi() % _walkable.size()]
	_timings = {}
	_backend.set("Algorithm", ASTAR)
	for size in GROUP_SIZES:
		var starts := PackedVector3Array()
		for i in size:
			starts.append(_walkable[_rng.randi() % _walkable.size()])
		var started := Time.get_ticks_usec()
		for start in starts:
			_backend.find_path(start, goal)
		_timings["astar_n%03d" % size] = Time.get_ticks_usec() - started
		_backend.clear_flow_cache()
		started = Time.get_ticks_usec()
		_backend.get_flow_directions(goal, starts)
		_timings["flow_n%03d" % size] = Time.get_ticks_usec() - started
	return ""


func get_manifest() -> Dictionary:
	return {"grid": "%dx%d" % [SIZE, SIZE], "walkable_cells": _walkable.size(), "group_sizes": GROUP_SIZES,
		"note": "flow_nNNN is one cold field build plus one batched sample of N positions"}
