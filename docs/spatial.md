# Spatial adapter (C-03)

`Node2D` and `Node3D` share no transform base class, so framework code that reads `position` or
`global_position` is tied to one dimension. The spatial adapter (`ISpatialAdapter`, C-03, M0-08)
gives every host node the same calling code.

## Contract

The contract is a method set, documented and checked in
[`spatial_adapter_contract.gd`](../godot/addons/cohors/core/spatial/spatial_adapter_contract.gd). It is
not a base class, so a C# implementation can conform too; `SpatialAdapterContract.missing_methods()`
and `tests/gdscript/test_spatial_adapter.gd` are the conformance check.

| Method | Meaning |
|---|---|
| `get_dimension() -> int` | `SpatialDimension.DIM_2D` or `DIM_3D`, fixed per adapter |
| `get_host() -> Node` | the node the adapter reads and writes |
| `get_sim_position() -> Vector2` | global position on the simulation plane |
| `set_sim_position(Vector2)` | moves the host; 3D keeps its height |
| `get_forward() -> Vector2` | normalized facing on the plane; `Vector2.ZERO` when undefined |
| `apply_transform(position, forward)` | sets position and, for a non-zero direction, facing |

Plane mapping: `Node2D` → global (x, y), facing its +X axis. `Node3D` → global (x, z), facing −Z
projected onto XZ (undefined, so zero, when it looks straight up or down); its height (y) is never
changed by the adapter.

Implementations: `SpatialAdapter2D` and `SpatialAdapter3D` in `godot/addons/cohors/core/spatial/`.

## Who must use it

Any **new or replacing** framework code that reads or writes an entity's simulation position or
facing goes through an adapter, never through `position`, `global_position`, `rotation`, or a cast to
`Node2D`/`Node3D`:

- entity identity and registry (M1-01..M1-03) when they record positions;
- selection and commands (M1-08, M1-09), vision (M5), navigation and movement (M2, M3);
- the simulation hand-off to presentation (M4), which uses the adapter on the Node side.

Not covered: visuals and MultiMesh
(presentation adapters, C-14, M4-04), and height/elevation rules beyond keeping the host's value.

Existing prototype scripts are not forced to adopt it; the tasks that replace them do (ADR-027).

## Picking seam (M0-10)

Input code picks and projects through a picking service instead of 3D-only globals (the former
`Raycaster` autoload is gone). `Picking.for_viewport(viewport)` returns the service for the active
dimension: a `Camera3D` in the viewport means `PickingService3D`, otherwise `PickingService2D`.

| Method | 2D | 3D |
|---|---|---|
| `pick(screen, mask) -> Dictionary` | physics point query at the world point; `{collider, position}` | camera ray (`intersect_ray` result) |
| `screen_to_world(screen)` | inverse canvas transform → `Vector2` | camera ray ∩ ground plane at `ground_height` → `Vector3`, or `null` |
| `world_to_screen(world) -> Vector2` | canvas transform | `Camera3D.unproject_position` |
| `get_dimension()`, `get_camera()` | `DIM_2D`, the active `Camera2D` | `DIM_3D`, the `Camera3D` |

Collision masks come from a `PickingProfile` resource (`select_mask`, `command_mask`), exported on
`SelectionManager` and `CommandManager`; defaults keep the prototype's values until M1-08/M1-09
replace those managers. Tests use fixed cameras in a `SubViewport`
(`tests/gdscript/test_picking.gd`), never the live window.
