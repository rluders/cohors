# Grid vision backend (C-15, M5-01)

`IVisionBackend` computes, per team, which grid cells are visible now and which were ever seen
(explored), and reports changes in batches (E-07). The C# `GridVisionBackend` is the reference and the
fallback; the C++ port (M5-02, [below](#native-backend-m5-02)) matches the rules below exactly.

| File | Role |
|---|---|
| [`dotnet/Vision/IVisionBackend.cs`](../godot/addons/cohors/dotnet/Vision/IVisionBackend.cs) | the contract, viewer/target types, and the E-07 event records |
| [`dotnet/Vision/GridVisionBackend.cs`](../godot/addons/cohors/dotnet/Vision/GridVisionBackend.cs) | the C# implementation (no Godot types) |
| [`native/rts_core/…/vision.hpp`](../native/rts_core/include/rts_core/vision.hpp) | `rts_core::VisionGrid`, the C++ port (no Godot types) |
| [`native/godot_extension/src/cohors_vision.hpp`](../native/godot_extension/src/cohors_vision.hpp) | `CohorsVision`, the extension class over it (packed arrays in and out) |
| [`dotnet/Vision/NativeVisionBackend.cs`](../godot/addons/cohors/dotnet/Vision/NativeVisionBackend.cs) | `NativeVisionBackend`, the `IVisionBackend` over `CohorsVision`, plus the `VisionImplementation` enum and the `VisionBackends.Create` switch |
| [`dotnet/Vision/VisionBenchmark.cs`](../godot/addons/cohors/dotnet/Vision/VisionBenchmark.cs) | GDScript handle for the benchmark only |

## Geometry and state

`Configure(world, teamCount)` copies the `NavigationWorld` (C-08) size, origin, and cell size, and
its blocked cells as sight blockers. The backend keeps its own visibility state and never writes to
the world, so navigation revisions are untouched. `SyncBlockers(world)` re-reads only chunks whose
revision changed; a blocker change recomputes visibility on the next `Compute`.

The grid is 2D in both modes (the plane is (x, z) in 3D). **Height rule:** elevation never affects
visibility; only blocked cells occlude. Per-unit Area3D shapes are not used.

## Rules (the parity contract)

- A viewer acts from the centre of its own cell. A cell is in range when its centre is within
  `Radius`: `dx² + dy² ≤ (Radius / CellSize)²` in cell units. The viewer's own cell is always seen;
  a viewer outside the grid sees nothing.
- **Line of sight.** The cells strictly between viewer cell and target cell on an integer Bresenham
  line must not be blockers. The line uses `err = dx + dy` (`dy` negated) and, per step, advances x
  when `2·err ≥ dy` and y when `2·err ≤ dx`; on a diagonal tie both advance. A blocker cell itself is
  visible: you see the wall, not behind it. **No corner cutting:** a diagonal step is blocked when
  both orthogonal neighbours of the step are blockers (the same rule as pathfinding's
  `NoCornerCutting`), so two diagonally touching walls are opaque; one blocker alone does not block.
- **Facing cone.** `ConeAngle` is the full angle in radians; 0 (or ≥ 2π, or a zero facing vector)
  means no cone. A cell is inside when `dot(d, facing) ≥ |d|·cos(ConeAngle/2) − 1e-9` (edge
  inclusive), with `d` the cell offset from the viewer cell and `facing` normalised.
- **Teams** never share visible or explored state. Teams outside `0..TeamCount-1` are rejected.
- **Explored** is set when a cell first becomes visible and never cleared.

## Events (E-07)

`Compute(tick)` returns one `VisionBatch` containing at most one `VisionChanged`,
`EntityRevealed`, and `EntityHidden` per team: revealed and hidden cell indices (`y * width + x`,
ascending) and the count of newly explored cells; entity IDs in ascending packed order. Entities are
tracked with `UpdateTargets` and are revealed when their cell is visible to a team. If nothing was
pushed since the last call the batch is empty and no work is done. Events are returned, not raised;
the GDScript signals arrive with M5-03.

## Native backend (M5-02)

`rts_core::VisionGrid` is a line-for-line port of `GridVisionBackend`: the same per-viewer
Bresenham walk over a blocker bitmap, the same float/double types and operation order (the core is
built with `-ffp-contract=off`), and the same diff. The C# class stays selectable; nothing about the
rules changes between backends, so the equivalence tolerance is **zero**: visible cells, explored
cells, and the E-07 batches are identical.

### Backend switch

```csharp
var vision = VisionBackends.Create(VisionImplementation.Auto);   // Auto | Managed | Native
```

| Value | Backend |
|---|---|
| `Auto` (0) | native when the `cohors_native` extension is loaded, else managed |
| `Managed` (1) | the C# `GridVisionBackend` (reference and fallback) |
| `Native` (2) | `NativeVisionBackend` over `CohorsVision`; `InvalidOperationException` when the extension is not loaded |

Both implement `IVisionBackend`. The Godot-facing `VisionManager` moves onto the backend in M5-03 and
will read the same switch.

### Boundary

`UpdateViewers`, `UpdateTargets` and `Compute` each cross once per call, however many viewers or cells
they carry (`NativeVisionBackend.BoundaryCalls` counts them). Viewers go in as parallel packed arrays
(`ids`, `teams`, 7 floats each); `compute` returns the changes as compressed rows grouped by team
(`cell_teams`, `revealed_cells`/`revealed_offsets`, `hidden_cells`/`hidden_offsets`,
`newly_explored`, then the entity groups), which `NativeVisionBackend` rebuilds into the same
`VisionBatch` records. `SyncBlockers` re-reads changed chunks in C# and sends the whole blocker bitmap
in one call, only if a chunk changed.

### Rounding rule at cell boundaries

- A world position maps to a cell with `floor((p − origin) / cellSize)` evaluated in `float`. A point
  exactly on a boundary belongs to the cell on its **positive** side (x = 0 with origin −4 and cell
  size 2 is cell 2). A point outside the grid, or one whose index overflows, is out of bounds: a
  viewer there sees nothing and a target there is never visible.
- A cell is in range when its centre is within the radius: `dx² + dy² ≤ (Radius / CellSize)²`, in
  `double`, so a cell exactly at the radius is **inside**.
- Line-of-sight ties (a line passing exactly between two cells) follow the integer Bresenham rule
  above: on a diagonal tie both axes step, so a blocker beside the diagonal does not occlude it; only
  blockers on the stepped cells do.
- The cone edge is inclusive with a `1e-9` tolerance, so a cell exactly on the edge is inside.

### Memory

`CohorsVision.get_memory_bytes()` sums the capacities of the blocker bitmap, two bytes-per-cell
state bitmaps per team (visible/explored and the scratch grid), the viewer and target tables, and
the per-team seen-target maps. A 256 × 256 grid with two teams is about 0.4 MB plus 16 bytes per
tracked entity; the budget for the 1,000-viewer case is 4 MB (asserted in the test). Measured: 0.34 MB at 100
viewers and 0.40 MB at 1,000.

## Tests and benchmark

`tests/csharp/NativeVisionBackendTest.cs` runs the C# and C++ backends side by side on 120 generated
maps (random walls, wall segments, 2 × 2 pillars, varied cell size and origin, viewers on centres,
edges and corners, cones, entities, moves, removals and blocker edits) and checks cells and batches at
every tick; it also covers the 1,000-viewer slice, the boundary calls, the rounding rule and the
switch. `native/rts_core/tests/test_vision.cpp` (Catch2) tests the core rules directly. The native
cases skip when the extension is not built, and fail with `COHORS_REQUIRE_NATIVE=1`.

`tests/csharp/GridVisionBackendTest.cs` covers radius, wall occlusion, team separation, explored vs
visible, batching, entities, the cone, and blocker sync. The `vision_grid` scenario
([benchmarks.md](benchmarks.md)) measures 100, 500, and 1,000 viewers on a 256 × 256 grid.

Local run on the shared 6-vCPU build VM (Godot 4.8 .NET, 60 measured frames, radius 8 cells, ~4 %
walls): p50 step time 1.7 ms at 100 viewers, 6.2 ms at 500, and 11.7 ms at 1,000 (p95 13.1 ms), all
within a 30 Hz tick. Indicative only; M5-02 compares the C++ port against these.

### Managed versus native (M5-02)

`vision_grid_backends` runs the same workload on both backends (same seed, walls, and movement),
local run on the shared 6-vCPU build VM (Godot 4.8 .NET, native Release-config extension built with
`cmake --build native/build`, 300 measured frames), p50 step time in ms (one batched viewer update plus
one Compute, including the packing across the boundary):

| Viewers | Managed | Native | Gain |
|---:|---:|---:|---:|
| 100 | 1.74 | 0.59 | 3.0× |
| 500 | 6.13 | 2.02 | 3.0× |
| 1,000 | 11.63 | 3.86 | 3.0× |

The visible cells of both teams were identical at every count (`identical_visible_cells`). Indicative
only; the shared VM adds noise.

## VisionManager on the backend (M5-03)

`VisionManager` drives fog and visibility from the backend through `VisionGrid`
([`dotnet/Vision/VisionGrid.cs`](../godot/addons/cohors/dotnet/Vision/VisionGrid.cs)), a packed-array
facade over `GridVisionBackend`. No circle or shape node is created per unit.

- **Viewers and targets** come from the `EntityRegistry` (every live Node entity is a target; one with
  a `sight_range`, `is_active` and `is_revealing()` is a viewer of its `team`) and, optionally, from a
  `SimulationFacade` (`simulation`, `simulation_team`, `simulation_sight_range`). The manager pushes
  them in two batches per physics frame.
- **Fog texture.** The pipeline is unchanged (a never-clearing shroud viewport, a visible layer, the
  blur overlay, `texture_units_per_world_unit` pixels per world unit). Each layer is now one image with
  one pixel per cell, painted from the backend state of `observing_team` when it changes:
  `get_explored_image()` (shroud color) and `get_visible_image()` (fog color). `grid_cell_size` is the
  cell side in world units; the grid origin is world (0, 0), as the texture was.
- **Hiding.** Node entities of other teams start hidden and are shown or hidden by the E-07 batches
  of `observing_team`; its own units are always shown (also in `is_entity_visible()` and
  `get_visible_units()`). Simulation entities have no node: their presentation applies visibility
  itself from the events or `is_entity_visible()`. Entities whose team is outside
  `0..team_count-1` are neither viewers nor targets. Changing `observing_team` at runtime rebuilds the
  fog and node visibility from the new team's backend state. Walls are passed with
  `set_blocked_cells()` and survive `resize()`.
- **Events (E-07).** Signals `vision_changed`, `entity_revealed`, `entity_hidden` and, with an
  `events` channel, `GameEvents.VISION_CHANGED / ENTITY_REVEALED / ENTITY_HIDDEN`: one per team and
  tick, never per cell or viewer.
- **`revealed_units` group.** The old manager scanned this group, which the sandbox scene set by hand
  on one soldier only (so the other units never revealed anything). The backend path never reads it;
  the sandbox scene still sets it on one soldier (`Soldier3`) for the legacy comparison. It is read
  only with `legacy_vision`.
- **`legacy_vision`** (default off) keeps the old per-unit path for comparison, and is the fallback
  when the C# backend cannot load. `dynamic_circle_2d`, `visibility_shape_3d` and `UnitVisionData`
  stay until the flag is removed in M5-05 or later. With the backend `get_vision_data()` is empty; the
  minimap does not use it (see Minimap below).
- **Cost.** The node count is constant (two layer nodes) at any unit count; the legacy path adds a
  fog circle, a shroud circle and a shape per unit (`test_vision_manager.gd` checks 1,000 units).

Measured at 1,000 units (headless Godot 4.8 .NET on the shared build VM, 1,000 bare `BaseEntity`
units on a 40 × 40 fog, three `_physics_process` frames, `Performance` monitors before and after
adding the units; the delta includes the 1,000 unit nodes themselves):

| Path | Nodes added | Static memory added |
|---|---:|---:|
| `legacy_vision` | 4,000 (1,000 units + 3,000 vision nodes) | 10.5 MB |
| Backend | 1,000 (the units only) | 2.6 MB |

Indicative only (one run; the shared VM adds noise).

Tests: `tests/gdscript/test_vision_manager.gd`.


## Minimap (M5-04)

`Minimap` is presentation only and owns no visibility state. It draws the fog from the manager's fog
texture (the same one the main view uses) and, in one canvas pass of its own `_draw`, one marker per
entity from the `EntityRegistry` that `VisionManager.is_entity_visible(id)` reports as visible to the
observing team. Live enemies outside vision are never drawn, and a despawned entity loses its marker on
the next refresh. Simulation units (`VisionManager.simulation`) are markers too. No node is created per
unit.

- Position: world plane position over `fog_size`, clamped to the map bounds, for `Node3D` (x, z) and
  `Node2D` alike.
- Color: the entity's `get_team_color()` if it has one, else `team_colors[team]`.
- Selection: set `selection_manager`; selected IDs get a ring.
- `resolution` (default 256x256) sets the size of the texture the fog is composed into.
- `get_marker_count()`, `get_marker_ids()`, `get_marker_color(id)` and `is_marker_selected(id)` expose the
  last refresh for tests. The sandbox is the only demo with a vision manager (3D); the logic is shared
  with 2D entities and tested for both.
