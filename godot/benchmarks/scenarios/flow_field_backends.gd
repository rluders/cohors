extends "res://benchmarks/scenarios/grid_pathfinding.gd"
## Managed versus native flow fields (M2-10, C-20 shape) on the grid_pathfinding map. Each tick picks
## one goal and, per implementation, times a cold field build (a sample call with no positions after
## clearing the cache) and, separately, one batched sample for each group size from 100 to 2,000
## units (cache hits). Systems: managed_build, native_build, managed_sample_nNNNN,
## native_sample_nNNNN (ms). Needs the cohors_native extension; local only, never on CI.

const GROUP_SIZES: Array[int] = [100, 250, 500, 1000, 2000]


func get_id() -> String:
	return "flow_field_backends"


func setup(root: Node, seed: int) -> String:
	if not ClassDB.class_exists(&"CohorsFlowField"):
		return "the cohors_native extension is not loaded; build native/ first (docs/native/README.md)"
	return super(root, seed)


func tick() -> String:
	var goal := _walkable[_rng.randi() % _walkable.size()]
	var groups := {}
	for size in GROUP_SIZES:
		var positions := PackedVector3Array()
		for i in size:
			positions.append(_walkable[_rng.randi() % _walkable.size()])
		groups[size] = positions
	_timings = {}
	for implementation in [MANAGED, NATIVE]:
		var name := "managed" if implementation == MANAGED else "native"
		_backend.set("Implementation", implementation)
		_backend.clear_flow_cache()
		var started := Time.get_ticks_usec()
		_backend.get_flow_directions(goal, PackedVector3Array())
		_timings[name + "_build"] = Time.get_ticks_usec() - started
		for size in GROUP_SIZES:
			started = Time.get_ticks_usec()
			_backend.get_flow_directions(goal, groups[size])
			_timings["%s_sample_n%04d" % [name, size]] = Time.get_ticks_usec() - started
	return ""


func get_manifest() -> Dictionary:
	return {"grid": "%dx%d" % [SIZE, SIZE], "walkable_cells": _walkable.size(), "group_sizes": GROUP_SIZES,
		"note": "build and sampling are timed separately; sampling hits the cache"}
