class_name ReferenceWorkload
extends RefCounted
## The reference workload (M0.5-01): one fixed map, spawn pattern, and destination pattern shared by
## the 2D and 3D reference scenarios. All map math is in metres on a plane (x, y), where y is the 3D
## z axis; the 2D scene scales it by PIXELS_PER_METER.
##
## Keep this stable: changing the map, the spawn pattern, or the destination pattern invalidates every
## comparison against the M0.5 baseline. Bump MANIFEST_VERSION if a change is unavoidable.

const MANIFEST_SCHEMA := "cohors.reference_workload_manifest"
const MANIFEST_VERSION := 1

const MIN_UNITS := 1
const MAX_UNITS := 5000
const SCALES: Array[int] = [100, 500, 1000, 2000]

## Square map centred on the origin.
const MAP_SIZE_M := 100.0
## Navigation cell size; obstacles are aligned to it.
const NAV_CELL_M := 4.0
## Obstacles as [x, y, width, height] in metres, aligned to NAV_CELL_M. The centre column forces
## paths through three gaps; the right block makes the return legs diverge.
const OBSTACLES: Array = [
	[-4.0, -40.0, 8.0, 20.0],
	[-4.0, -8.0, 8.0, 16.0],
	[-4.0, 24.0, 8.0, 16.0],
	[20.0, -4.0, 8.0, 8.0],
]
## Units spawn on a grid in this rectangle [x, y, width, height] (the left part of the map).
const SPAWN_AREA: Array = [-46.0, -46.0, 30.0, 92.0]
## Each grid point moves at most this fraction of a cell, from the seeded generator.
const SPAWN_JITTER := 0.25
## Every unit walks to its spawn point mirrored across x = 0, then back, forever.
const DESTINATION_PATTERN := "mirror_x_ping_pong"
## 2D scale.
const PIXELS_PER_METER := 32.0


## The manifest that fully describes one workload instance. JSON-safe.
static func build_manifest(scenario_id: String, dimension: String, workload: String, scene: String,
		unit_scene: String, unit_count: int, seed: int, run_index: int) -> Dictionary:
	var version := Engine.get_version_info()
	var manifest := {
		"schema": MANIFEST_SCHEMA,
		"schema_version": MANIFEST_VERSION,
		"scenario": scenario_id,
		"dimension": dimension,
		"workload": workload,
		"scene": scene,
		"unit_scene": unit_scene,
		"unit_count": unit_count,
		"seed": seed,
		"run_index": run_index,
		"godot": {
			"version": "%s.%s" % [version["string"], "mono" if ClassDB.class_exists("CSharpScript") else "standard"],
			"build": String(version.get("hash", "")),
		},
		"map": {"size_m": MAP_SIZE_M, "nav_cell_m": NAV_CELL_M, "obstacles": OBSTACLES.duplicate(true)},
		"spawn": {"area": SPAWN_AREA.duplicate(), "pattern": "grid_jitter", "jitter": SPAWN_JITTER},
		"destinations": DESTINATION_PATTERN,
	}
	if dimension == "2d":
		manifest["pixels_per_meter"] = PIXELS_PER_METER
	return manifest


## Spawn points in metres for the manifest's unit_count, seed, and spawn settings: a row-major grid
## that fills the spawn area, each point jittered by the seeded generator. Same manifest, same points.
static func spawn_points(manifest: Dictionary) -> Array[Vector2]:
	var count := int(manifest["unit_count"])
	var area: Array = manifest["spawn"]["area"]
	var jitter := float(manifest["spawn"]["jitter"])
	var origin := Vector2(float(area[0]), float(area[1]))
	var size := Vector2(float(area[2]), float(area[3]))
	var rows := maxi(1, ceili(sqrt(count * size.y / size.x)))
	var columns := ceili(float(count) / rows)
	var cell := Vector2(size.x / columns, size.y / rows)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(manifest["seed"])
	var points: Array[Vector2] = []
	for index in count:
		var grid := Vector2(index % columns + 0.5, index / columns + 0.5)
		var offset := Vector2(rng.randf_range(-jitter, jitter), rng.randf_range(-jitter, jitter))
		points.append(origin + (grid + offset) * cell)
	return points


## The far end of a unit's ping-pong leg.
static func mirror(point: Vector2) -> Vector2:
	return Vector2(-point.x, point.y)


static func obstacle_rects(manifest: Dictionary) -> Array[Rect2]:
	var rects: Array[Rect2] = []
	for obstacle: Array in manifest["map"]["obstacles"]:
		rects.append(Rect2(float(obstacle[0]), float(obstacle[1]), float(obstacle[2]), float(obstacle[3])))
	return rects


## Walkable navigation cells (Rect2 in metres): the map grid minus the obstacle cells.
static func walkable_cells(manifest: Dictionary) -> Array[Rect2]:
	var size := float(manifest["map"]["size_m"])
	var step := float(manifest["map"]["nav_cell_m"])
	var obstacles := obstacle_rects(manifest)
	var cells: Array[Rect2] = []
	var per_side := int(size / step)
	for row in per_side:
		for column in per_side:
			var cell := Rect2(-size / 2.0 + column * step, -size / 2.0 + row * step, step, step)
			var blocked := false
			for obstacle in obstacles:
				if obstacle.intersects(cell):
					blocked = true
					break
			if not blocked:
				cells.append(cell)
	return cells
