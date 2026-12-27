# Navigation backends (C-07)

Callers ask a navigation **backend** for paths, and never ask the engine directly. Swapping a backend
(a fake, the Godot navmesh in M2-02, the grid in M2-06, native code in M2-09) needs no caller
change.

## The contract (`INavigationBackend`)

It is a method set, not a base script, so GDScript and C# can both implement it. The names are
snake_case in both languages because GDScript calls C# methods by their declared names.
`NavigationBackendContract.METHODS` lists them, and `NavigationBackendContract.missing_methods(node)`
checks a node.

| Method | Returns |
|---|---|
| `get_dimension()` | `SpatialDimension.DIM_2D` or `DIM_3D` |
| `prepare(profile, map: RID)` | binds a `NavigationProfile` and a map (an invalid `RID` for grid backends); `false` for a null or invalid profile |
| `find_path(from, to)` | the path as `PackedVector3Array` (3D) or `PackedVector2Array` (2D): the start, snapped onto the map, first and the goal last; empty when unprepared, mismatched, or unreachable |
| `find_paths(queries)` | the batch form: `[from, to]` pairs in, paths out in the same order |
| `next_path_position(from, to)` | the first path point away from `from`, or `from` when there is no path |
| `is_reachable(from, to)` | `bool` |
| `get_revision()` | an opaque map or grid revision; compare with `==` only, never order |
| `clamp_moves(froms, tos)` | batch walkability clamp (M3-02): per pair, `tos[i]` when the straight step stays on walkable ground, else the step slid along x or along y/z, else `froms[i]`; a start already off walkable ground is not held; empty when unprepared or malformed |

- **Positions** are `Vector2` in 2D and `Vector3` in 3D.
- **No nulls:** a method never returns `null` where an empty result is defined.
- **Long paths:** a path longer than `max_path_points` keeps its first points; re-query to continue.
- **Synchronous:** every method answers immediately. `find_paths` is the batching seam: collect
  queries and submit them once per tick, within `query_budget`. Nothing is called per entity per
  frame.

**C#:** extend `Cohors.Navigation.NavigationBackend` (`addons/cohors/dotnet/Navigation/`) and
override `FindPath3D` and/or `FindPath2D`, plus `get_revision` when needed. The base binds the
profile, applies the point cap, and provides the batch and next-position forms. It also provides
`clamp_moves` over `IsWalkablePoint`, which accepts everything by default. The grid backend overrides
it with blocked cells, and the navmesh backends with the map's closest point through a cache.

**GDScript:** a `Node` with the same eight methods.

GDScript cannot use C# global class names as static types. Load a C# backend by path
(`load("res://addons/cohors/dotnet/Navigation/NavmeshBackend3D.cs").new()`), type it as `Node`, and
check it with `NavigationBackendContract.implements()`.

## Godot navmesh backends (M2-02)

`NavmeshBackend3D` and `NavmeshBackend2D` answer the contract over a `NavigationServer3D` or
`NavigationServer2D` map. They create no `NavigationAgent` and no node per unit.

- **Binding:** `prepare(profile, map_rid)` needs a valid map and a profile of the backend's
  dimension. Call it again to rebind.
- **Paths:** `NavigationServer*.map_get_path` (optimized), filtered by `NavigationLayers` (all by
  default), so they match an agent's path on the same map.
- **Unreachable goals:** Godot returns a path to the closest reachable point; the backends return an
  empty path when it ends farther than `max(agent_radius, cell_size)` from the goal.
- **Before the first sync** (map iteration 0), they return empty paths instead of querying.
- **Revision:** `"map_id:iteration_id"`, so a rebind or a change to the map gives a new value.

## `NavigationProfile`

`addons/cohors/features/navigation/navigation_profile.gd`, a Resource:

| Field | Meaning |
|---|---|
| `domain` | movement domain id (M11-01), default `ground` |
| `dimension` | 2 or 3 |
| `agent_radius`, `agent_height` | world units (metres in 3D, pixels in 2D) |
| `max_slope_degrees` | 0..90, 3D only |
| `cell_size`, `chunk_size` | grid cell edge, and chunk edge in cells |
| `cost_multipliers` | terrain → multiplier (> 0) |
| `diagonal_policy` | `NEVER`, `NO_CORNER_CUTTING`, `ALWAYS` |
| `max_path_points`, `query_budget`, `cache_ttl_seconds` | path cap, queries per tick, cache lifetime (0 = no cache) |

`get_warnings()` lists impossible settings instead of crashing: a radius larger than the cell, zero
or negative sizes, non-positive costs, a cap below 2, and a negative TTL. `prepare` refuses a profile
with warnings.

Tests: `tests/gdscript/test_navmesh_backends.gd` builds 2D and 3D maps from server calls, with a wall
and an island: paths go around the wall, the island is unreachable, and the revision changes.
`tests/gdscript/test_navigation_contract.gd`: Each case runs against a GDScript fake and a C#
fake (`tests/fixtures/navigation/`), covering empty results, unreachable targets, batching, the cap,
2D, and the profile round trip.

## Movement domains (M11-01)

`features/navigation/`: `MovementDomain`, `MovementDomainRegistry`, `DomainConnector`, `DomainNavigation`.
Pure GDScript over the C-07 contract: no new backend type and no change to any backend.

- A `MovementDomain` is a registered, stable id (`ground`, `water`, `air`, ...) with the dimension it
  serves (0 = either). A new `MovementDomainRegistry` already holds `ground`.
- `NavigationProfile.domain` (default `ground`) selects the domain of a unit. The per-unit constraints
  (radius, height, slope, costs) stay on the profile.
- `DomainNavigation.bind_backend(domain, backend)` serves a domain with a backend. Domains do not share
  a grid, obstacles, altitude rules or costs unless a game binds the same backend to both on purpose.
  `find_path` / `find_paths(profile, ...)` run on the profile's domain backend only (one backend call per
  batch), so a ground query cannot see water or air-only space. With only `ground` bound the answers
  are the backend's own, unchanged.
- A path changes domain only through a `DomainConnector` (ramp, shore access, landing/take-off pad,
  portal): an id, a `kind` label, a position in each domain, an extra `cost`, and `bidirectional`.
  `find_route` / `find_routes` return legs (`{domain, path, connector}`), one backend path per domain,
  choosing the cheapest chain of connectors (path length plus connector costs, never revisiting a
  domain). Ties break on connector ids; ids are ordered by text, so the result does not depend on
  insertion order.
- Refusals are structured: `bind_backend`, `add_connector`, `validate_domain` and `validate_query` return a
  `DomainNavigation.Reason` (`OK`, `UNKNOWN_DOMAIN`, `UNBOUND`, `INVALID_BACKEND`, `DIMENSION_MISMATCH`,
  `INVALID_CONNECTOR`, `DUPLICATE_CONNECTOR`); a query that cannot run answers empty packed arrays typed
  from its `from`, never `null`. `validate_query` also checks profile dimension against the domain backend.
- `get_revision()` combines every bound backend's revision with the connector set; editing an added
  connector bumps it (its id cannot change). Cross-domain routes are cached against it, the cache is
  cleared when it changes and capped at `MAX_CACHED_ROUTES` (`get_route_cache_stats()`).
- The route search prunes branches costlier than the best route, sorts connector ids once, and asks each
  backend for all candidate legs of a step in one `find_paths` call.

Tests: `tests/gdscript/test_movement_domains.gd` (ground/water/air with a shore and a landing pad):
isolation, explicit transitions, one-way connectors, batching, determinism, revision invalidation.
`MovementSystem` integration (#276): a unit's domain is `UnitMover.navigation_profile.domain` (exported
as `navigation_profile` on `UnitEntity` / `UnitEntity2D`; ground without one). The system answers its
orders through `MovementSystem.domain_navigation` (or a ground-only `DomainNavigation` over
`navigation_backend`): one `find_routes` call per tick, which is one backend `find_paths` batch per domain,
within each domain backend's `query_budget`. Units stay in their domain; following a cross-domain route
(boarding at a shore, landing at a pad) is not done by the system. Walkability clamps and steering groups
are per domain too. Tests: `tests/gdscript/test_movement_system_domains.gd`. Demo: `demo/domains/`.

### Movement domains: game test matrix (#346)

The planned demo game ([rluders/cohors-game-demo](https://github.com/rluders/cohors-game-demo),
`movement-domains-and-test-matrix.mdx`) lists 14 acceptance rows and six integration checkpoints for
ground, naval and air units. `demo/domains/` is the map for the rows Cohors can answer: one tank, one
boat and one aircraft (8 m) on a 40 × 30 grid with a ridge (top 3 m), a lake and a structure (top 4 m).

| Matrix row | Answer | Test |
|---|---|---|
| Ground path | the tank goes around the ridge, never through a blocked cell | `test_domains_matrix.gd` (2D/3D) |
| Water navigation | the boat crosses the lake on water cells only | `test_domains_matrix.gd` (2D/3D) |
| Shore boundary | a boat ordered onto land fails `unreachable` and stays on the lake (no clamp to the nearest water) | `test_domains_matrix.gd` (2D/3D) |
| Air movement | the aircraft flies straight over ridge, lake and structure; an order outside the map fails | `test_domains_matrix.gd` (2D/3D) |
| Direct LOS blocked / clear, Naval LOS | ridge and structure tops block direct fire near the ground, not to or from the aircraft at altitude | `test_domains_matrix.gd` (`LineOfFireBridge`; `AttackComponent` with `requires_line_of_fire`, 2D and 3D), `tests/csharp/DomainCombatTest.cs` (`AttackSystem`) |
| Air-to-air, air-to-ground | `AttackSystem` hits at the entities' heights over ridge and structure, once | `DomainCombatTest.cs` |
| Air target filter | only through the height rule: a weapon with `max_height_difference` 2 m cannot reach the aircraft | `test_domains_matrix.gd` (`AttackComponent`), `DomainCombatTest.cs` |
| Vision height | `VisionGrid` with the height-aware policy and per-viewer heights: the aircraft sees the boat over the ridge, the tank does not; the ground right behind the ridge stays hidden | `test_domains_matrix.gd`, `test_vision_height.gd` (through `VisionManager`) |

The ground vehicle footprint, air collision, range boundary and indirect fire rows are covered by the
navigation profile, steering, attack and projectile tests, not by this map.

Checkpoints, against the current source:

1. Distinct ground, water and air navigation: yes (`MovementDomain`, one backend per domain).
2. Simultaneous per-domain queries: yes (`DomainNavigation`, one batch per domain).
3. Altitude kept through simulation and snapshots: **yes**. A node unit's height is its own `y`; the
   `MovementSystem` never rewrites it and starts its queries from it. In the simulation path (#350) each
   `SimulationWorld` unit has a height: air units keep their altitude, ground and water units follow the grid
   elevation, and `SnapshotBuffer` (schema v2) carries it to the 3D presentation (see `simulation.md`).
4. Attack range, target validation and line of fire in 3D: **partly**. `AttackSystem` and `AttackComponent`
   (`requires_line_of_fire`, #351) test line of fire at the entities' heights with the same rule. There is
   no target-layer (domain) mask: a ground weapon is kept off aircraft only by `MaxHeightDifference`.
5. Height-aware vision for aircraft: yes (#352). `VisionManager` gives each viewer its own height (a node
   unit's `y`, a simulation unit's snapshot height) plus its `vision_eye_offset` or `viewer_eye_height`, and
   sees each target at its own height, so an aircraft sees over a ridge and an aircraft behind a ridge is
   visible from a viewer whose line to it clears the ridge.
6. Projectiles against air and naval targets: **yes** (#353). `ProjectileSimulation` moves projectiles in
   3D and hits against the target's height: a shot climbs to an aircraft at altitude, a shot under it does not
   hit it, and an arcing shell hits where its simulated arc comes down. Projectiles carry the weapon's
   target-layer mask, and blasts measure distance in 3D (see `docs/projectiles.md`).

Each "partly" or "no" is a missing contract for a follow-up issue; the demo does not work around them.

## Grid world (C-08)

`Cohors.Navigation.Grid.NavigationWorld` (`addons/cohors/dotnet/Navigation/Grid/`) is the grid
that the grid backends (M2-06, M2-07) and the bake (M2-04) work on. It is plain C# with no Godot
types, so the native port can share the model.

- **Always 2D.** In 3D the grid plane is (x, z), and height is a per-cell attribute.
- **Layout:** `widthCells` × `heightCells` cells of `cellSize`, from (`originX`, `originY`), grouped in
  `chunkSize` × `chunkSize` chunks; edge chunks may be partial.
- **Conventions.** These are frozen; changing them breaks baked maps.
  - World to cell floors: `cell = floor((world - origin) / cellSize)`, so negative coordinates work.
  - **Cost** is a `ushort` multiplier in 1/100 units (`100` = normal).
  - **Elevation** is a `float` height above the plane in world units, not an integer level.
  - **Blocked** cells are never walkable.
- **Reads:** `GetCell`, `IsWalkable`, `WorldToCell`, `CellToWorld` (the cell centre), `ChunkOf`,
  `InBounds`. Reads outside the grid return `GridCell.OutOfBounds` (blocked, maximum cost), never an
  exception.
- **Neighbours:** `Neighbors(cell, policy)` returns in-bounds neighbours in a fixed order (E, W, S, N,
  then the diagonals). `NoCornerCutting` drops a diagonal next to a blocked orthogonal neighbour.
- **Revisions:** setters (`SetCell`, `SetCost`, `SetElevation`, `SetBlocked`) bump only the edited
  chunk's revision, and only when a value actually changes. `Revision` counts every change in the
  world.
- **Storage:** `Serialize()` writes a versioned little-endian binary (magic `CNWG`, version 1, sizes,
  layout, revisions, packed per-chunk arrays). `Deserialize` rejects a wrong magic, a wrong version,
  a bad header, truncated data, or trailing bytes with a `NavigationWorldFormatException` that says
  what is wrong.
- **`ContentHash()`:** a deterministic FNV-1a over the serialized bytes; identical grids hash
  equally.

Tests: `tests/csharp/NavigationWorldTest.cs`.

## Grid bake (M2-04)

`NavigationGridBaker` (`addons/cohors/features/navigation/editor/navigation_grid_baker.gd`) is a
`@tool` node that turns a level into a `NavigationGridResource` (C#, `[GlobalClass]`). The resource
holds the `NavigationWorld` binary format and answers `is_blocked`, `cost_at`, `world_to_cell`,
`blocked_count` and `content_hash` from GDScript; C# reads it through `World`.

**Workflow:** add the node to the level scene and set `source_root` (a `Node2D` or `Node3D`: that
picks the 2D or 3D bake) and `output_path`. Then press **Bake navigation grid** in the inspector, or
call `bake()`. The bake is always an explicit action and only reads the scene. It returns, and prints,
a summary: dimensions, cells, blocked/walkable counts, islands removed, memory estimate, bake time,
hash, and warnings.

**Settings:**
- `cell_size`, `chunk_size`, `agent_radius`, `agent_height`; a `profile` (`NavigationProfile`)
  overrides all four.
- `collision_mask`: the layers of the parent body that count as obstacles.
- 3D only: `ground_level` and `max_step`.
- `map_bounds`: empty means the extent of all collision and navigation geometry.
- `block_border`, `block_islands`, `max_cells`.

**Rules:**
- **Grid plane:** (x, y) in 2D, (x, z) in 3D. Elevation is left at 0; the height work comes later.
- **3D obstacles:** a shape is an obstacle when its vertical extent overlaps
  (`ground_level + max_step`, `ground_level + agent_height`). A floor at ground level is not an
  obstacle, but it still sets the bounds.
- **Blocked cells:** a cell is blocked when its centre lies within `agent_radius` of an obstacle's
  footprint (its projected convex hull, polygon, circle, or segment).
- **Navigation geometry:** when any `NavigationRegion2D/3D` is present, only cells whose centre lies
  on one of its polygons are walkable. Their cost is `round(travel_cost * 100)`.
- **Border and islands:** `block_border` walls off the outer ring of cells. `block_islands` keeps
  only the largest 4-connected walkable area (the first in row-major order on a tie).
- **Size limit:** a grid over `max_cells` is refused, and the error gives the memory estimate
  (7 bytes per cell).
- **Determinism:** baking the same scene twice gives the same hash. A bake writes no revisions.

**Supported geometry:**

| 3D | 2D |
|---|---|
| `BoxShape3D`, `SphereShape3D`, `CylinderShape3D`, `CapsuleShape3D` (as a cylinder) | `RectangleShape2D`, `CircleShape2D`, `CapsuleShape2D` |
| `ConvexPolygonShape3D`, `ConcavePolygonShape3D` (per triangle) | `ConvexPolygonShape2D`, `ConcavePolygonShape2D` and `SegmentShape2D` (as segments) |
| `CollisionPolygon3D` (convex parts, extruded by depth) | `CollisionPolygon2D` (solids as a polygon, segments as segments) |
| `NavigationRegion3D` polygons | `NavigationRegion2D` polygons |

Anything else (for example `HeightMapShape3D`, `WorldBoundaryShape*`, `SeparationRayShape*`) is skipped
with a warning in the summary and the output, never left as a silent hole. Rendered meshes are never
read.

Tests: `tests/gdscript/test_navigation_grid_bake.gd` over `tests/fixtures/navigation/grid_bake_level_{2d,3d}.tscn`.

A `NavigationGridResource` loaded from a file stays in memory for the session, one per resource path
(#398): Godot's C# bindings cannot revive the managed side of a cached C# resource after the .NET GC
collected it, and reloading a map would then hand out a grid that fails every call ("Handle is not
initialized") and aborts the engine in its finalizer. `tests/gdscript/test_navigation_grid_reload.gd`
reloads a map grid and a grid file under GC pressure in a child process.

## Runtime obstacles (M2-05)

`NavigationGridRuntime` (C# `Node`, `[GlobalClass]`) owns a working copy of a baked
`NavigationGridResource` (`Grid`). Gameplay places and removes obstacles on it. The baked resource is
never modified, and clearing restores its values.

| Method | Effect |
|---|---|
| `set_area_blocked(rect: Rect2, blocked: bool)` | Blocks (or unblocks) every cell whose square overlaps the rectangle on the grid plane. Touching an edge is not overlap. |
| `set_circle_blocked(center: Vector2, radius: float, blocked: bool)` | Every cell whose square comes closer than `radius`, plus the cell containing the centre. |
| `set_cells_blocked(cells: Rect2i, blocked: bool)` | Cell-space form, over `[position, end)`. |
| `clear_area` / `clear_circle` / `clear_cells` | Restore the baked blocked flag, cost, and elevation. |
| `apply_updates(updates: Array)` | Batch. Each entry is a Dictionary with an area (`rect`, `cells`, or `center` + `radius`) and either `blocked` (default `true`) or `clear: true`. A malformed entry applies nothing. |
| `get_revision()`, `get_chunk_revision(chunk)`, `is_blocked`, `cost_at`, `world_to_cell`, `chunk_of`, `reset()` | Queries; `reset()` drops all runtime obstacles. |

Each call, and each `apply_updates` batch:
- bumps every chunk with at least one changed cell **exactly once**;
- emits `chunks_changed(chunks: Array[Vector2i], revision: int)` **once**, with those chunks in
  first-touched order.

Cells that already hold the target value change nothing. So repeating an update, or clearing an empty
area, bumps no revision and emits no signal. Path and flow-field caches (M2-06, M2-07) key on the
chunk revisions. C# consumers read the live grid through `World`.

The domain is `NavigationObstacleMap` (pure C#): `Begin()`, then `FillCells` / `FillRect` /
`FillCircle` with `ObstacleOp.Block`, `Unblock`, or `Clear`, then `Commit()`. Its fill path does
not allocate; the touched-chunk buffers are sized once.

**Overlapping obstacles:** runtime blocks are not reference-counted. Clearing an area restores the
baked cells even where another runtime obstacle overlaps, so re-apply the obstacles that remain.

**Threading:** updates run on the main thread in M2; there is no locking. Multi-threaded updates are
out of scope.

Tests: `tests/csharp/NavigationObstacleMapTest.cs`, `tests/gdscript/test_navigation_grid_runtime.gd`.

## Grid pathfinding (M2-06, C# interim)

`GridNavigationBackend` (C# `NavigationBackend`, `[GlobalClass]`) answers C-07 over a grid. It reads
`Runtime` (a `NavigationGridRuntime`, live with obstacles) or, without one, `Grid` (a baked
`NavigationGridResource`). The profile supplies the dimension and `diagonal_policy`, and the map RID is
ignored.

**Exports:** `Algorithm` (`AStar`, `Dijkstra`) and `MaxExpansions` (default 100,000).

**Paths:** a path starts at the query start, passes through the centres of the intermediate cells
(3D: plane (x, z), y = cell elevation), and ends at the query goal. `get_revision()` is the grid
revision, so caches invalidate on runtime obstacles. `get_last_query()` returns
`{status, expanded, cost, cells}` for diagnostics.

The search is `GridPathfinder` (pure C#):

- **Costs are integers.** Entering a cell costs its cell cost (1/100 multiplier) × 1000 straight, or
  × 1414 diagonally. The grid's cell cost *is* the terrain multiplier; the profile's
  `cost_multipliers` by terrain name apply when a bake writes them.
- **Diagonals** follow the profile: `NEVER` (4-neighbour), `NO_CORNER_CUTTING` (a diagonal needs both
  orthogonal neighbours walkable), `ALWAYS`.
- **Heuristic:** octile distance (Manhattan with `NEVER`) × the lowest walkable cell cost in the grid.
  Scaling by the lowest cost keeps A* admissible and consistent **even when terrain costs are below 1**
  (cell cost < 100). Without the scaling, A* could overestimate and return a costlier path than
  Dijkstra. The lowest cost is recomputed only when the grid revision changes.
- **Deterministic ties:** lower f, then lower h, then lower row-major cell index. Neighbours are
  visited in a fixed order. Repeated queries return identical paths.
- **Endpoints:** the goal must be in bounds and walkable, and the start in bounds; anything else is
  `InvalidEndpoint`. A blocked start is allowed, so a unit can step out of it.
- **Results:** `Found`, `Unreachable` (open set exhausted), `BudgetExceeded` (stopped at
  `MaxExpansions`), or `InvalidEndpoint`. Each result carries the cells, the cost, and the expanded
  count.
- **Allocation:** search buffers are reused between queries on grids of the same size (generation
  stamps, no clearing). It is not thread-safe.

**Micro-benchmark:** scenario `grid_pathfinding` (local only). On the reference machine (Ryzen 9
5900X), 128×128 grid, seed 1:

| Algorithm | p50 | p95 | p50 expanded cells |
|---|---|---|---|
| A* | 2.7 ms | 16.7 ms | ~1.8k |
| Dijkstra | 10.1 ms | 19.6 ms | ~7.1k |

This is the interim tier; the C++ port is M2-09.

Tests: `tests/csharp/GridPathfinderTest.cs`, `tests/gdscript/test_grid_navigation_backend.gd` (including
validity against `NavmeshBackend3D` on the same map), and `tests/gdscript/test_grid_pathfinding_scenario.gd`.

## Flow fields (M2-07, C# interim)

Units sharing a destination share **one** field per goal; nothing is built per entity.

**`GridNavigationBackend` API:**
- `get_flow_direction(goal, position)` returns a unit vector on the grid plane (`Vector2`, or
  `Vector3` with y = 0). It is zero in the goal cell, in a cell that cannot reach the goal (including
  blocked cells), and without a grid.
- `get_flow_directions(goal, positions)` is the batch form. It takes a `PackedVector2Array` or
  `PackedVector3Array`, does one field lookup, and returns the directions in order, identical to the
  single calls.
- `get_flow_cache_stats()` returns `entries`, `bytes`, the two limits, `hits`, `misses`,
  `invalidations`, and `evictions`. `clear_flow_cache()` drops every field.

**`FlowField`** (pure C#) is a reverse Dijkstra from the goal cell, with the same integer costs and
diagonal rules as `GridPathfinder`:
- A cell's cost-to-goal equals the A* path cost from it.
- Its direction points to the first cell of that path. Ties keep the first neighbour in the fixed
  order, so builds are deterministic.
- `Dependencies` lists **every chunk the build read**, with its revision: the reachable region plus
  the blocked cells bordering it, not just the goal chunk.

**`FlowFieldCache`:**
- **Key:** goal cell plus diagonal policy.
- **Validity:** an entry is used only while every dependency chunk keeps its revision. A runtime
  obstacle in a contributing chunk invalidates it; a change in a chunk the field never read does not.
- **Memory limit:** LRU eviction. **At most 32 fields and 16 MiB** by default
  (`FlowCacheMaxEntries`, `FlowCacheMaxBytes` on the backend). A field costs 9 bytes per grid cell
  (8-byte cost, 1-byte direction) plus 12 per dependency, so a 256×256 field is about 576 KiB. A
  field larger than the whole budget is returned but not cached.
- One cache serves one grid; it is main-thread only.

**Crossover:** scenario `flow_field_vs_astar` (local only). It compares one cold field build plus a
batched sample against N individual A* queries. Reference machine (Ryzen 9 5900X), 128×128 grid,
seed 1, p50 ms per group:

| N | 1 | 2 | 4 | 8 | 16 | 32 | 64 |
|---|---|---|---|---|---|---|---|
| A* | 3.0 | 6.7 | 14.0 | 30.5 | 58.8 | 119.9 | 244.7 |
| Flow field | 31.4 | 31.4 | 31.5 | 31.4 | 31.5 | 31.4 | 31.4 |

The flow field breaks even at about **8 units** and wins from there. A cache hit removes the build
cost entirely. The field covers the whole reachable region (a full 128×128 build here); the C++ port
is M2-10.

Tests: `tests/csharp/FlowFieldTest.cs`, `tests/gdscript/test_grid_flow_field.gd`.

## Native grid search (M2-09)

The C++ core (`native/rts_core`: `GridMap`, `Pathfinder`) is a port of `GridPathfinder`. It uses the
same integer costs, neighbour order, and tie keys (f, then h, then cell index). The adapter class
`CohorsGridPathfinder` exposes it.

**Backend switch:** `GridNavigationBackend.Implementation`. It is configuration only, set in the
inspector or with `set("Implementation", …)`; no code changes.

| Value | Uses |
|---|---|
| `Auto` (default) | native when the `cohors_native` extension is loaded, otherwise managed |
| `Managed` | the C# `GridPathfinder`: the reference and the fallback; always available |
| `Native` | the C++ pathfinder; queries fail with an error when the extension is not loaded |

`get_implementation()` returns `"native"` or `"managed"`.

**Boundary:** the grid crosses the boundary as packed arrays (cost, blocked) **only when the world or
its revision changes**. Queries cross in batches: `find_paths` sends the whole batch in one call
(`[sx, sy, gx, gy]` per query), and the results return as packed status, cost, expanded, offset, and
cell arrays. No per-cell call crosses the boundary.

**Equivalence:** `tests/gdscript/test_native_pathfinding.gd` runs 600 queries over 120 generated grids
(8–48 cells per side, random walls, costs from 0.5 to 8, every diagonal policy, A* and Dijkstra).
Status, cost, and endpoints must match. In practice the **paths are identical**, so there are no
tie-breaking differences to list; if a future change makes them diverge, record the rule here rather
than forcing one implementation to copy the other. The CI native job runs this suite with
`COHORS_REQUIRE_NATIVE=1`. Catch2 covers the core cases in `native/rts_core/tests/test_pathfinding.cpp`.

**Before and after:** scenario `grid_pathfinding_backends` (local only). Reference machine (Ryzen 9
5900X), 128×128 grid, seed 1, ms per query:

| | p50 | p95 | p99 |
|---|---|---|---|
| A*, managed (C#) | 2.77 | 17.01 | 21.45 |
| A*, native (C++) | 0.24 | 1.23 | 1.55 |
| Dijkstra, managed | 10.33 | 19.96 | 20.72 |
| Dijkstra, native | 0.55 | 1.04 | 1.13 |

The `grid_pathfinding` and `flow_field_vs_astar` scenarios pin `Managed`, so their numbers keep
measuring the C# tier.

## Native flow fields (M2-10)

`rts_core::build_flow_field` is a port of `FlowField`: the same reverse Dijkstra, integer costs,
neighbour order, and ties. It also returns the indices of the chunks the build read. The
`CohorsFlowField` adapter class samples in batches: `sample_2d(PackedVector2Array)` and
`sample_3d(PackedVector3Array)` each return **one packed direction per input** from one boundary call,
never a Dictionary per entity.

**Switch:** `GridNavigationBackend.Implementation`, the same as for paths. `get_flow_direction(s)`
uses the native field when it is native (or `Auto` with the extension loaded), and the C# field
otherwise. `get_flow_cache_stats()` reports the cache in use, and `clear_flow_cache()` clears both.

**Cache key and invalidation** are unchanged from M2-07. Both implementations use the generic
`FlowFieldCache<T>`:

| Rule | Value |
|---|---|
| Key | goal cell plus diagonal policy |
| Dependencies | every chunk the build read (reachable region and the blocked cells around it), each with the chunk revision captured in C# at build time |
| Valid while | the grid has the same size and every dependency chunk keeps its revision; any change in such a chunk, including a newly blocked cell, invalidates it; a change elsewhere does not |
| Eviction | LRU, at most `FlowCacheMaxEntries` (32) fields and `FlowCacheMaxBytes` (16 MiB) |

**Memory:** a native field costs 9 bytes per cell plus 12 per dependency, like a managed one, so the
same limits hold. The 16 MiB default is well inside the "navigation/vision grids" allowance in
plan/10 (15 % of the high-water budget, about 77 MB at 1k units).

**Equivalence:** `test_native_pathfinding.gd` compares the sampled direction of **every cell** of 60
generated grids (all policies). The tolerance is `Vector2.is_equal_approx`: both normalise the same
integer step in single precision. It also checks the cache hit, the invalidation by a blocked
contributing chunk, and a 1,000-position batch in one call.

**Build and sampling,** reported separately: scenario `flow_field_backends` (local only). Reference
machine (Ryzen 9 5900X), 128×128 grid, seed 1, p50 ms:

| | Build | Sample 100 | 250 | 500 | 1,000 | 2,000 |
|---|---|---|---|---|---|---|
| Managed (C#) | 31.08 | 0.021 | 0.032 | 0.058 | 0.111 | 0.217 |
| Native (C++) | 1.70 | 0.010 | 0.013 | 0.020 | 0.035 | 0.067 |

The build is about 18× faster; sampling 2,000 units is about 3× faster and well under a millisecond
either way. The C# field stays selectable for tests and as the fallback until M3 proves the native
path in the demo.

## Debug overlays (M2-11)

`NavigationGridOverlay2D` (`Node2D`) and `NavigationGridOverlay3D` (`Node3D`), in
`addons/cohors/debug/`, draw a grid for developers. `NavigationGridOverlayModel` holds the shared
logic. The overlays only read: the baked `grid` resource, an optional `runtime_path` (live state and
chunk revisions), and an optional `backend_path` (flow arrows and the path, which therefore follow the
backend's `Implementation`).

**Exported toggles:**

| Export | Default | Meaning |
|---|---|---|
| `enabled_in_editor` | on | draw the baked grid in the editor |
| `enabled_at_runtime` | **off** | draw during gameplay; editor overlays never run in play unless this is on |
| `max_cells` | 4096 | draw budget; a larger grid shows a square window around the hovered cell (`stats.truncated`) |
| `show_cell_bounds`, `show_blocked`, `show_costs`, `show_chunks`, `show_flow`, `show_path`, `show_hover` | all on except flow and path | layers |
| `flow_goal`, `path_from`, `path_to` | — | inputs on the grid plane ((x, y) in 2D, (x, z) in 3D) |
| `track_mouse`, `hover_point` | on | at runtime hover follows the mouse (3D: a ray onto the plane at `height`); otherwise `hover_point` |
| `height` (3D) | 0.05 | drawing height above the ground |

**Layers:**
- **Cost shading:** blue below normal, amber to red above, up to cost 5.
- **Blocked cells:** red.
- **Chunk boundaries:** yellow.
- **Flow arrows:** green, sampled in one batched call.
- **Path:** cyan.
- **Hover panel:** the cell, walkable or blocked, cost, chunk and its live revision, flow direction,
  and the profile values in use (cell size, chunk size, radius, diagonal policy, implementation).

**Implementation:** no node per cell.
- 2D draws immediate-mode in `_draw`.
- 3D uses one `ImmediateMesh` and one `Label3D`. Both are internal, unowned children created only
  while the overlay is active and freed when it is not, so toggling leaks nothing and nothing is saved
  into the scene.
- Setting the toggles does not edit the scene, so the scene is never marked dirty. `stats` reports
  `drawn_cells`, `truncated`, `flow_arrows`, and `path_points`.

**Demo:** `demo/navigation/navigation_overlay_2d.tscn` and `_3d.tscn` (launcher entry "Navigation
overlay"). Left click sets the flow goal and the path end, and right click toggles a wall cell.

Tests: `tests/gdscript/test_navigation_overlays.gd`.


## Combat terrain facts (M8-09)

Combat reads elevation and layout through the shared geometry snapshot (`SnapshotCoverGeometry`), never `Cost`. Terrain tags and occluder heights for cover live in the snapshot's companion data, separate from navigation cost; see [combat.md](combat.md#cover-and-terrain-queries-m8-09).
