extends "res://benchmarks/scenarios/grid_pathfinding.gd"
## Managed versus native grid search (M2-09, C-20 shape): the grid_pathfinding map and queries, each
## run through the C# GridPathfinder and the C++ rts_core pathfinder on the same backend node.
## Systems: managed_astar, native_astar, managed_dijkstra, native_dijkstra (ms per query). Needs the
## cohors_native extension; local only, never on CI.


func get_id() -> String:
	return "grid_pathfinding_backends"


func setup(root: Node, seed: int) -> String:
	if not ClassDB.class_exists(&"CohorsGridPathfinder"):
		return "the cohors_native extension is not loaded; build native/ first (docs/native/README.md)"
	return super(root, seed)


func tick() -> String:
	var queries: Array = []
	for i in QUERIES_PER_TICK:
		queries.append([_walkable[_rng.randi() % _walkable.size()], _walkable[_rng.randi() % _walkable.size()]])
	_timings = {}
	for algorithm in [ASTAR, DIJKSTRA]:
		_backend.set("Algorithm", algorithm)
		for implementation in [MANAGED, NATIVE]:
			_backend.set("Implementation", implementation)
			var name := "%s_%s" % ["managed" if implementation == MANAGED else "native", "astar" if algorithm == ASTAR else "dijkstra"]
			_timings[name] = []
			for query: Array in queries:
				var start := Time.get_ticks_usec()
				_backend.find_path(query[0], query[1])
				_timings[name].append(Time.get_ticks_usec() - start)
	return ""


func get_manifest() -> Dictionary:
	return {"grid": "%dx%d" % [SIZE, SIZE], "walkable_cells": _walkable.size(), "queries_per_tick": QUERIES_PER_TICK,
		"note": "the same queries per tick through both implementations"}
