extends RefCounted
## Grid pathfinding micro-benchmark (M2-06, C-20 shape): a seeded 128x128 grid with walls and costed
## patches; each tick runs QUERIES_PER_TICK random queries with A* and the same queries with Dijkstra
## through GridNavigationBackend. Reports per-query time (p50/p95/p99) per algorithm, and the
## expanded-cell counts. Local only; never on CI.

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const GRID_BACKEND := "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"
const SIZE := 128
const QUERIES_PER_TICK := 8
const ASTAR := 0
const DIJKSTRA := 1
## GridNavigationBackend.Implementation: this scenario measures the C# reference (M2-06).
const MANAGED := 1
const NATIVE := 2

var _rng := RandomNumberGenerator.new()
var _backend: Node
var _walkable: Array[Vector3] = []
var _timings := {}


func get_id() -> String:
	return "grid_pathfinding"


func get_dimension() -> String:
	return "3d"


func get_unit_count() -> int:
	return 0


func setup(root: Node, seed: int) -> String:
	_rng.seed = seed
	var cells := SIZE * SIZE
	var cost := PackedInt32Array()
	cost.resize(cells)
	cost.fill(100)
	var elevation := PackedFloat32Array()
	elevation.resize(cells)
	var blocked := PackedByteArray()
	blocked.resize(cells)
	# Walls: 40 random horizontal or vertical segments with gaps; costed patches: 30 squares.
	for i in 40:
		var vertical := _rng.randi() % 2 == 0
		var fixed := _rng.randi_range(4, SIZE - 5)
		var from := _rng.randi_range(0, SIZE / 2)
		var length := _rng.randi_range(SIZE / 4, SIZE / 2)
		for k in length:
			var a := from + k
			if a >= SIZE or k % 23 == 11:
				continue
			blocked[(a * SIZE + fixed) if vertical else (fixed * SIZE + a)] = 1
	for i in 30:
		var cx := _rng.randi_range(0, SIZE - 9)
		var cy := _rng.randi_range(0, SIZE - 9)
		var value := _rng.randi_range(150, 500)
		for y in 8:
			for x in 8:
				cost[(cy + y) * SIZE + cx + x] = value
	var grid: Resource = load(GRID_RESOURCE).new()
	var error: String = grid.set_cells(SIZE, SIZE, 1.0, 32, Vector2.ZERO, cost, elevation, blocked)
	if not error.is_empty():
		return error
	_walkable.clear()
	for i in cells:
		if blocked[i] == 0:
			_walkable.append(Vector3(i % SIZE + 0.5, 0, i / SIZE + 0.5))
	var profile := NavigationProfile.new()
	profile.dimension = SpatialDimension.DIM_3D
	profile.max_path_points = cells
	_backend = load(GRID_BACKEND).new()
	_backend.set("Grid", grid)
	_backend.set("Implementation", MANAGED)
	root.add_child(_backend)
	if not _backend.prepare(profile, RID()):
		return "grid backend rejected the profile"
	return ""


func tick() -> String:
	var queries: Array = []
	for i in QUERIES_PER_TICK:
		queries.append([_walkable[_rng.randi() % _walkable.size()], _walkable[_rng.randi() % _walkable.size()]])
	_timings = {"astar_query": [], "dijkstra_query": [], "astar_expanded": [], "dijkstra_expanded": []}
	for algorithm in [ASTAR, DIJKSTRA]:
		var name := "astar" if algorithm == ASTAR else "dijkstra"
		_backend.set("Algorithm", algorithm)
		for query: Array in queries:
			var start := Time.get_ticks_usec()
			_backend.find_path(query[0], query[1])
			_timings[name + "_query"].append(Time.get_ticks_usec() - start)
			_timings[name + "_expanded"].append(_backend.get_last_query().get("expanded", 0))
	return ""


func get_system_timings() -> Dictionary:
	return _timings


func get_manifest() -> Dictionary:
	return {"grid": "%dx%d" % [SIZE, SIZE], "walkable_cells": _walkable.size(), "queries_per_tick": QUERIES_PER_TICK,
		"note": "*_expanded systems are expanded-cell counts; the report divides them by 1000 like usec, so read them as thousands of cells"}


func teardown() -> void:
	if is_instance_valid(_backend):
		_backend.queue_free()
	_backend = null
	_walkable.clear()
