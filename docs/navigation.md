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

- **Positions** are `Vector2` in 2D and `Vector3` in 3D.
- **No nulls:** a method never returns `null` where an empty result is defined.
- **Long paths:** a path longer than `max_path_points` keeps its first points; re-query to continue.
- **Synchronous:** every method answers immediately. `find_paths` is the batching seam: collect
  queries and submit them once per tick, within `query_budget`. Nothing is called per entity per
  frame.

**C#:** extend `RTSFramework.Navigation.NavigationBackend` (`addons/cohors/dotnet/Navigation/`) and
override `FindPath3D` and/or `FindPath2D`, plus `get_revision` when needed. The base binds the
profile, applies the point cap, and provides the batch and next-position forms.

**GDScript:** a `Node` with the same seven methods.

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
