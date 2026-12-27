# C# Resource lifetime (#497)

**Rule:** a C# `Resource` that games save in `.tres` files and load again must keep a strong managed
reference to itself while Godot's resource cache holds it. `NavigationGridResource` does this; any
other C# Resource that hits the abort below needs the same keep.

## Why

Godot 4.8's C# bindings track a C# `RefCounted` object with a GC handle. When only the managed wrapper
still references the native object, the handle becomes weak, so the .NET GC can collect the wrapper.
Its finalizer then frees the native object, but it runs some time after the collection. If, in that
window, `load()` takes the native object from the resource cache (a sub-resource such as a map's grid
is cached as `map.tres::id`), the refcount goes from 1 to 2 and Godot swaps the weak handle for a
strong one. The target is already gone, so the swap releases the handle and the object has no
managed side. Calls on it fail with `System.InvalidOperationException: Handle is not initialized`
(in `ScriptManagerBridge.SwapGCHandleForType`), and the pending finalizer aborts the engine:
`FATAL: Condition "gchandle.is_released()" is true` in `mono_object_disposed_baseref`, from
`GC.RunFinalizers`.

The code is the same on Godot `master` as of 2026-12-27; upstream tracks the race in
godotengine/godot#112067 (a cached `CompressedTexture2D`), #83762 and #124587 (closed, no MRP).

## How Cohors keeps a grid

`NavigationGridResource` keeps a static set of the grids that `ResourceLoader.GetCachedRef(path)`
returns. Its `Data` setter, which the loader calls, queues a deferred check, because the loader sets
a top-level file's path and caches it after the properties. That check adds the grid when the cache
holds it and drops grids another load replaced in the cache. `NOTIFICATION_PREDELETE` drops a grid
too. A grid built in code, or loaded with `CACHE_MODE_IGNORE`, is not cached and is not kept. A grid
that enters the cache only through `take_over_path` or `ResourceSaver` with `FLAG_CHANGE_PATH` is not
kept: no property is set then. Memory stays flat: one kept grid per cached path.

## Other C# Resources

| Type | Saved in `.tres` today | Keep needed |
| --- | --- | --- |
| `NavigationGridResource` | `demo/movement/movement_map.tres` (sub-resource), saved grid files | yes, done |
| `BuildingDefinition` | `demo/construction/tower.tres`, `barracks.tres` | only if a game drops every user of the definition and loads it again; not seen yet |
| `AbilityDefinition`, `DamageTypeMatrixResource`, `EnvironmentGeometryResource`, `StatusEffectData`, `UpgradeData` | none in the repository | not until games save them and reload them while the GC runs |

Do not pin every C# Resource: a kept Resource stays in memory for the session. Add the keep when a
type is loaded, dropped and loaded again, and the abort appears.

## Reproduce

`tools/repro/csharp-cached-resource.gd` loads `movement_map.tres` 5000 times, calls the grid, drops
both and forces a full GC (without waiting for finalizers) before the next load. It prints the object
count and memory every 500 loads. `tools/repro/run-csharp-cached-resource.sh N` runs it N times and
counts the aborts. Without the keep it aborted in 2 of 3 runs on the 6-vCPU build VM; with it, it
passes 10 of 10. `tests/gdscript/test_navigation_grid_reload.gd` runs a shorter loop in a child
process (`tests/fixtures/navigation/grid_reload_check.gd`). The child drains the finalizers before
quitting: without that, wrappers that were collected but not finalized yet are left at shutdown
("Leaked unsafe reference"), and their finalizers can race the runtime teardown.
