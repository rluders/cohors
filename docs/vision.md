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

The grid is 2D in both modes (the plane is (x, z) in 3D). **Height rule (default, policy `Flat`):**
elevation never affects visibility; only blocked cells occlude. An opt-in `HeightAware2_5D` policy
(M8-07) changes that; see [Height-aware line of sight](#height-aware-line-of-sight-m8-07). Per-unit
Area3D shapes are not used.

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

## Height-aware line of sight (M8-07)

`GridVisionBackend.EnableHeightAware(options)` switches the backend from `Flat` to `HeightAware2_5D`;
`DisableHeightAware()` switches back. **Without the opt-in nothing changes**: the flat Bresenham path,
its corner rule and its tests are untouched, and the C++ backend stays `Flat` (no native height-aware
tier; a native tier needs ADR-026 benchmark evidence first).

**Units and coordinates.** All heights are world units on the Y axis of 3D (the 2D XY / 3D XZ plane
mapping of the grid is unchanged; cell mapping and negative/boundary rules are still C-08).

| Datum | Source |
|---|---|
| ground elevation per cell | `EnvironmentCell.GroundElevation` of the shared environment snapshot (M8-10, absolute Y); 0 without a snapshot |
| occluder bit and top per cell | `EnvironmentCell.Occlusion` / `OccluderTopHeight` of the same snapshot (absolute Y); `Unknown` and `Open` cells occlude as terrain only; an occluder with unknown top uses `DefaultBlockerHeight`. Without a snapshot: the flat blockers and their `SetBlockerTop` tops (#421, see below) |
| viewer eye | `VisionViewer.Height`: the viewer's own absolute height (3D `y`, an aircraft's altitude), NaN for a viewer on the ground; `VisionViewer.EyeHeight`: the eye offset above that. Absolute eye = `max(ground, Height) + EyeHeight` (ground + offset for NaN) |
| target point (cells) | the target cell's occluder top if it has one above its ground (walls are seen by their top), else ground + `CellSampleHeight` |
| target point (entities) | `VisionTarget.Height`: the entity's own absolute height, NaN on the ground |

A cell occludes up to `max(ground, explicit top)`; a blocked cell **without** an explicit top occludes up to
`ground + DefaultBlockerHeight` (default 2). Missing height data is therefore a finite wall, never an
infinite one, and a ground cell with no data simply occludes as terrain.

**Rule.** The ray runs from the viewer's eye above its cell centre to the target point above the target
cell centre; its height is linear in distance. A supercover walk (exact integer comparisons) visits every
cell the centre-to-centre segment crosses and samples the ray at the projection of that cell's centre, where the terrain is evaluated too (bilinear between
the nearest cell-centre elevations, so a planar ramp never blocks itself, also off-axis). A cell
occludes when `ray < top - 1e-6` (so a ray exactly at a top, or on a straight ramp, passes: boundary
inclusive for the viewer). The viewer cell and the target cell are never tested, so same-cell targets are
visible, walls are visible, and an out-of-grid viewer sees nothing. A segment through an exact cell corner
is blocked only when both cells beside the corner occlude (the height-aware counterpart of the flat
no-corner-cutting rule); otherwise it passes. Range, facing cone, per-team state and explored cells work as
before.

**Updates.** The backend owns no height store: `SetEnvironment(snapshot)` hands it the host's committed
`EnvironmentGeometrySnapshot` (its size and cell layout must match the vision grid), and `Compute` / `TraceRay` pin
that one snapshot for the whole batch. A new snapshot (a host commit at the tick boundary: terrain, occluders, tops)
replaces the old at the next `Compute`, which still emits one E-07 `VisionChanged` / `EntityRevealed` /
`EntityHidden` per team with the existing ordering.

**Two ways to supply heights (#421).** A game with environment geometry binds it as above
(`VisionManager.environment`). A game without one gives its walls a height directly:
`GridVisionBackend.SetBlockerTop(cell, top)` (`VisionGrid.set_blocked_height(cells, blocked, top_height)`,
`VisionManager.set_blocked_cells(cells, true, top_height)`). Without a snapshot the ground is at 0, the flat
blockers are the occluders, a blocker with a top occludes up to it, and a blocker without one up to
`DefaultBlockerHeight`; a top is read only while its cell is a blocker, and unblocking a cell through
`VisionGrid` / `VisionManager` drops its top. **The environment wins:** while a snapshot is set, its occluders and
tops are the only height data, and blocker tops are kept but not read (clearing the snapshot uses them again).
With neither a snapshot nor any blocker top the height-aware policy stays `Flat`. `VisionManager` says so: a
configuration warning in the editor while `height_aware` is on and `environment` is empty, and one `push_warning`
at run time on the first update with no height data (so `environment` may still be set after `_ready`).

```gdscript
# Environment geometry (ground elevation, occluders and tops from M8-10):
vision.height_aware = true
vision.environment = $EnvironmentGeometryRuntime
# Or, without an environment: the ridge occludes up to 4 m, the other walls up to default_blocker_height.
vision.height_aware = true
vision.set_blocked_cells(ridge_cells, true, 4.0)
vision.set_blocked_cells(wall_cells)
```
Entities are revealed when their *cell* is visible. An entity with a `Height` above its cell's target point (an
aircraft) is also revealed to a team when one of its viewers, in range and cone, has a clear ray from its eye to that
height: an aircraft behind a ridge is seen from the ground while the ground under it stays fogged. Raising a ray's
end only raises the ray, so an entity at or below its cell's target point needs no extra test. The Flat policy
ignores every height.

**Change detection (#352).** `UpdateViewers` / `UpdateTargets` keep an entry, and do not mark the grid dirty,
while its cell (and its team, radius, facing and cone) is unchanged and, height-aware, its heights stay within
`HeightAwareOptions.HeightBand` of the values last computed with (default 0: any change recomputes). A steady
tick therefore costs one push and no recompute. Under the Flat policy the check reads no height: it is one
dictionary lookup per entry (the same one the update already did) and a cell comparison. The Flat kernel itself
is unchanged; viewer sights grouped by team are built only for the height-aware elevated-target pass, and only
when a target is above its cell.

**Benchmarks (#352).** Local runs on the shared build VM (not the reference machine, not CI), `--seed 7
--warmup 60 --frames 300`, base `98a2a8c` against this change, alternating, p50 / p95 ms per step; the VM is
noisy, so compare the pairs, not the absolute values.

`vision_grid` (Flat policy, every viewer moves every tick, so every tick recomputes), mean over nine runs each:

| viewers | base p50 / p95 | #352 p50 / p95 |
|---|---|---|
| 100 | 2.30 / 2.44 | 2.33 / 2.50 |
| 500 | 8.78 / 9.28 | 8.77 / 9.38 |
| 1,000 | 16.87 / 17.78 | 16.84 / 18.04 |

Six of the nine #352 runs predate the per-team grouping of the elevated-target pass, which the Flat path never
runs. The first version of this change, which resolved every viewer's sight in both policies, measured 20.1–23.0
p50 at 1,000 viewers in the same session (+34 %); it is replaced.

`vision_height` (height-aware, 2,000 node units through `VisionManager`, 20 % aircraft at 10 m, two teams,
40 × 40 grid, a ridge of top 8 m; one tick times three steps), mean over three runs each:

| step | base p50 / p95 | #352 p50 / p95 |
|---|---|---|
| `vision_step_still` (nothing moved) | 105.8 / 118.0 | 14.3 / 15.5 |
| `vision_step_in_cell` (every unit moved inside its cell) | 105.5 / 118.0 | 13.6 / 14.9 |
| `vision_step_cross` (every unit changed cell) | 105.4 / 118.0 | 108.8 / 114.9 |

Base recomputes on every push, so its three steps cost the same. With #352 only a cell or height-band change
recomputes; the rest of a still step is the manager's GDScript feed. The full recompute is about 3 % dearer
than base: aircraft eyes are higher (longer rays that clear the ridge) and elevated targets get their own pass.

**Limitations (2.5D).** One ground height and one occluder top per cell: no overhangs, tunnels, bridges
with a walkable layer below, or several vertical surfaces per cell. A cell is sampled at its centre, so a
ridge narrower than two cells is softened by the terrain interpolation (use an occluder top for a sharp wall). Cells are
looked at at their target point, entities at their own height; viewers in the same team do not share eye heights.

**Debug.** `GridVisionBackend.TraceRay` (`VisionGrid.trace_ray`, `VisionManager.trace_ray`) returns every
sampled cell with ray height, occluder top and the first blocking cell, from the same kernel as `Compute`.
`VisionRayDebug3D.show_trace` draws it: blue eye-to-target line, green bar where the ray clears a cell,
red where it is occluded, yellow cross on the first blocker.

Manager: `height_aware`, `default_blocker_height`, `cell_sample_height`, `viewer_eye_height`, `height_band`;
`environment` (an `EnvironmentGeometryRuntime`). The manager gives each viewer its own height (a 3D node's
`global_position.y`, or a simulation unit's snapshot height from `get_heights()`; 2D nodes stand on the ground) and its eye offset: the entity's optional
`vision_eye_offset`, else `viewer_eye_height`. Targets get their own height the same way. `height_band` (default
0.25) is the backend's `HeightBand`. Tests: `tests/csharp/GridVisionHeightTest.cs`,
`tests/gdscript/test_vision_height.gd`.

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
  them in two batches per physics frame (`step_backend()`; turn `auto_step` off to drive it from your own
  tick, #387).
- **Fog texture (#313).** One L8 image with one pixel per cell, built from the backend state of
  `observing_team` in one boundary call (`VisionGrid.get_fog_pixels`): 255 visible, `explored_alpha`
  (default 64) explored, 0 unexplored. It is uploaded to one `ImageTexture` with `update()` (or
  `set_image()` when the grid size changes) only on the steps the fog changes: a vision change of
  `observing_team`, new walls, a new team, a resize, or `reveal_fog`. `get_fog_image_texture()` is the
  same object for the manager's lifetime, so `FogOfWarManager` and `Minimap` bind it once;
  `get_fog_upload_count()` counts the uploads. No SubViewport renders the fog. `grid_cell_size` is the
  cell side in world units (the shader's `world_units_per_texel`); the grid origin is world (0, 0). See
  [Fog presentation](#fog-presentation-313).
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
- **Timed reveals (#446).** `reveal_area(team, center, radius, ticks, line_of_sight = false)` and
  `reveal_entity(team, entity_id, radius, ticks, line_of_sight = false)` return a handle for
  `extend_reveal()`, `cancel_reveal()` and `get_reveal_ticks_left()`. The manager counts the time in vision
  steps (it ages each reveal after the step's `compute`, so a reveal of `ticks` is in the result of the next
  `ticks` steps) and ends an entity reveal when its entity is neither a target this step nor live in the
  registry. The backend holds the reveals by handle (`VisionGrid.set_reveal` / `remove_reveal`,
  `GridVisionBackend.SetReveal` with a `VisionReveal`) and keeps no time. In `Compute` each reveal marks the
  cells within its radius of its centre cell, ignoring blockers and heights, or, with `LineOfSight`, like a
  viewer (and as a sight for elevated targets); an entity reveal takes its centre and height from the tracked
  target, so it follows it with no extra boundary call, and adds the entity to a per-team set that
  `DiffTargets` treats as visible, also with radius 0 (then no cell is marked). A reveal is neither a viewer
  nor a target: no registry entry, no minimap marker, no event of its own; only what it shows changes the
  batch. Reveals survive `resize()` (the manager pushes them again). The native backend has no reveals; the
  manager always uses `GridVisionBackend`.
- **`revealed_units` group and `legacy_vision`.** Both are gone (M5-05). The old manager scanned the
  group and created a fog circle, a shroud circle and an `Area3D` shape per unit; those scenes and
  scripts (`dynamic_circle_2d`, `visibility_shape_3d`, `UnitVisionData`, the `VisibilityField` node,
  `get_vision_data()`) are deleted, so no per-unit vision node path exists. Without the C# backend (no
  .NET build) the manager warns and does nothing: there is no fallback.
- **Cost.** The manager has no child nodes at any unit count
  (`test_vision_manager.gd` checks 1,000 units).

Measured at 1,000 units (headless Godot 4.8 .NET on the shared build VM, 1,000 bare `BaseEntity`
units on a 40 × 40 fog, three `_physics_process` frames, `Performance` monitors before and after
adding the units; the delta includes the 1,000 unit nodes themselves):

| Path | Nodes added | Static memory added |
|---|---:|---:|
| Old per-unit path (measured in M5-03, since removed) | 4,000 (1,000 units + 3,000 vision nodes) | 10.5 MB |
| Backend | 1,000 (the units only) | 2.6 MB |

Indicative only (one run; the shared VM adds noise).

Tests: `tests/gdscript/test_vision_manager.gd`.


## Minimap (M5-04, #312)

`Minimap` is presentation only and owns no visibility state. It draws the fog from the manager's fog
`ImageTexture` (`get_fog_image_texture()`, the same one the main view uses) and, in one canvas pass of its own `_draw`, one marker per
entity from the `EntityRegistry` that `VisionManager.is_entity_visible(id)` reports as visible to the
observing team. Live enemies outside vision are never drawn, and a despawned entity loses its marker on
the next refresh. Simulation units (`VisionManager.simulation`) are markers too. No node is created per
unit.

- Position: world plane position over `fog_size`, clamped to the map bounds, for `Node3D` (x, z) and
  `Node2D` alike.
- Color: the entity's `get_team_color()` if it has one, else `team_colors[team]`.
- Selection: set `selection_manager`; selected IDs get a ring.
- `resolution` (default 256x256) sets the size of the texture the fog is composed into.
- Background (#386): `background_color` fills the map, and `background_texture` (optional, a picture
  of the ground) is stretched over the whole map rectangle on top of it. Both are drawn inside
  `CombinedViewport` below the fog (`BackgroundColor`, then `BackgroundTexture`, then the multiplied
  `FogOfWarTexture`), and the markers and footprint are drawn over the composed texture. Both can be
  changed at runtime; setting the texture to null shows the color alone. The sandbox shows its ground
  texture on the minimap. Rendering the picture from the map is left to the game.
- Input: a left click or left drag centres `camera` on the map point under the cursor
  (`CameraController.center_on` in 3D, which tweens through `move_to_position`, at `ground_height`;
  `CameraController2D.center_on` in 2D). Every mouse button press (not the wheel) emits
  `minimap_clicked(world_position, button)`, so a game can map right click to a move order. Points past
  the edge clamp to the map. `minimap_to_world` is the inverse of `world_to_minimap`.
- Camera footprint: with `camera` set, the minimap outlines what the main view shows, in
  `footprint_color`. In 3D it is the four screen corners projected on the `ground_height` plane; when a
  corner ray is parallel to the ground or points away from it (the view reaches the horizon), nothing is
  drawn. In 2D it is the camera's visible rect. `camera` is optional: without it no footprint is drawn
  and clicks only emit the signal.
- `get_marker_count()`, `get_marker_ids()`, `get_marker_color(id)`, `is_marker_selected(id)` and
  `get_camera_footprint()` expose the last refresh for tests. The sandbox is the only demo with a vision manager (3D); the logic is shared
  with 2D entities and tested for both.

## Fog presentation (#313)

The fog reaches the screen without a render pass of its own. `VisionManager` keeps one L8 image (one
pixel per cell: 255 visible, `explored_alpha` explored, 0 unexplored) and uploads it to one
`ImageTexture` only on the steps the fog changes; idle frames upload nothing. `FogOfWarManager`'s
`detailed_fog_of_war.gdshader` samples that texture directly with linear filtering, keeps the
depth-based world-position reconstruction and the `outer_margin_for_fade_out` edge fade, and scales it
with `world_units_per_texel` (= `grid_cell_size`). `Minimap` multiplies the same texture over its
background. The manager scene has no children: the two always-updating `SubViewport`s, the blur overlay
and the `Revealer` are gone (`reveal_fog` now writes 255 into every texel).

The explored value defaults to 64, the old 0.25 shroud, so explored ground keeps 75 % fog. The old
layers were also bilinear-scaled from one pixel per cell, so the fog edge is the same one-cell ramp; only
the old extra blur pass (mip level 1 of the composed texture) is gone, which made edges slightly softer.

Before/after on the shared VM (`fog_presentation` scenario, 256 × 256, 64 viewers, a change every 10
ticks): a step with a vision change fell from about 8.8 to 5.5 ms p50 (p95 about 10.5 to 5.8 ms); idle
steps are unchanged; GPU time could not be measured headless. Details:
[performance/fog-presentation/report.md](performance/fog-presentation/report.md).

## 2D/3D parity and the overlay (M5-05)

**Visibility rules.** One 2D grid decides everything. A 3D node projects to the plane (x, z) and a 2D
node uses (x, y), so the same rules apply in both: a cell is visible to a team when it is inside a
viewer's radius, in line of sight (walls block; the wall cell itself is seen), and inside the viewer's
facing cone if it has one. Explored cells stay explored. Elevation, camera and screen position are not
inputs. Facing cones are fed through the optional entity properties `vision_facing` (plane `Vector2`)
and `vision_cone_angle` (full angle, radians); without them a viewer sees all around.

**Parity tests** (`tests/gdscript/test_vision_parity.gd`). The same grid (32 × 32, 1 m cells), walls,
three viewers (one with a 90° cone) and tracked enemies are built in a `Node2D` world and a `Node3D`
world; the 3D units sit at different heights on purpose, which must not matter. The tests assert equal
visible and explored cells for both teams, equal per-entity visibility, and that each unit's `visible`
flag equals the grid result in 2D and in 3D (the 3D visual reveal).

**Overlay** (`debug/vision_overlay_2d.gd`, `vision_overlay_3d.gd`, shared `vision_overlay_model.gd`).
Add `VisionOverlay2D` or `VisionOverlay3D`, set `manager_path` to the `VisionManager`, then toggle:

| Property | Shows |
|---|---|
| `enabled_at_runtime` (off by default) | master switch; off draws nothing, frees the 3D mesh and stops processing |
| `show_hidden` / `show_explored` / `show_visible` | cells the observing team has not seen / saw before / sees now |
| `show_blocked` | walls (sight blockers); a wall is always drawn as blocked |
| `show_radii` | each viewer's radius outline |
| `show_cones` | the facing cone of viewers that have one (off: they show the plain radius circle) |
| `max_cells`, `height` (3D) | draw budget (a window around the first viewer) and drawing height |

Cells come from the backend itself (one batched `get_overlay_bytes` call per redraw), not from the fog
texture, so the overlay shows exactly what the rules decided. It draws immediate-mode in one node (2D)
or one internal `MeshInstance3D` (3D), never creates a node per cell or viewer, and reads the manager
without writing to it; both join the group `cohors_vision_overlay`, which the debug dock
([debug-dock.md](debug-dock.md)) uses for its overlay switch; toggling it leaves the node count unchanged (tested). The demo
`demo/vision/vision_overlay_{2d,3d}.tscn` binds keys to the toggles (`O`, `1`–`6`).

**Performance check (1,000 viewers, 128 × 128 grid, both dimensions).** The test times one manager
step (feed from the registry, compute, apply the batch; fog repaint excluded). Median on the shared
6-vCPU VM, Godot 4.8 .NET: about 28 ms in 3D in a quiet run, 44–71 ms in 2D and up to 154 ms in 3D
under load, of which roughly 60 % is the GDScript feed. Vision's frozen share is 20 % of the 30 Hz
tick, 6.7 ms ([performance-budgets](../website/content/docs/reference/performance-budgets.mdx)), so
**this is a miss**, and the test prints the figures (`MISS`). It asserts only a loose 250 ms regression
ceiling because the VM swings 3×. The cost is the per-frame GDScript feed and the C# tier; the C++
backend (M5-02) and feeding from simulation snapshots instead of nodes are the ways to close it, and
are outside this task.

**`legacy_vision` removed.** M5-04 moved the minimap off the per-unit data, so the flag and the legacy
path are deleted here instead of being extended; the zero-node requirement of M5-03 is now
unconditional (`test_no_legacy_vision_path_remains`).

Tests: `tests/gdscript/test_vision_parity.gd`, `tests/gdscript/test_vision_manager.gd`.

## Team memory: seen enemies and danger (#454)

A computer player that respects fog forgets an enemy the moment it leaves sight; vision keeps explored
cells, not what was seen there. `TeamMemory` (`addons/cohors/dotnet/Vision/TeamMemory.cs`, GDScript face
`TeamMemoryBridge`) keeps, per team, what its units learned and where it lost them.

- **Sightings.** Each update, for each team, every entity of another team that the team sees now is written
  with its position, the tick, its team and the game's `kind` number. Memory reads visibility only through
  `ITeamSight` (`VisionBackendSight` over the vision backend), so a hidden enemy never reaches it, and a
  remembered one keeps its last seen place while it moves out of sight.
- **Forgetting.** A sighting not refreshed in an update is dropped when the team sees its place now (the place
  is empty, or the entity is gone), or after `SightingExpiryTicks` unseen ticks (0: never). A permanent
  sighting (a building) never expires, but still clears when its place is seen empty. `ReportDeath(id, x, y)`
  drops the sighting for each team that sees the death (the entity or the place); a team that did not see it
  keeps the sighting until it looks.
- **Danger map.** A coarse float grid per team (its own size, cell size and origin). `AddDanger(team, x, y,
  amount, radius)` puts all of `amount` in the point's cell and amount × (1 − d / radius) in every cell whose
  centre is within `radius`; negative amounts lower it, never below zero. The game decides what feeds it (a
  loss, a known enemy with its strength and reach). Each update subtracts `DangerFadePerTick` × the ticks
  since the last one. Reads: the value at a point, and the safest or most dangerous cell whose centre lies in
  a rectangle (ties: nearest the rectangle's centre, then row-major).
- **Path cost.** `DangerCostOverlay` is an `IGridCostOverlay` for `GridPathfinder.Find`: entering a navigation
  cell costs danger × weight more (100 = one normal cell; capped), so a scout or worker routes around a place
  where others died. `TeamMemoryBridge.find_path(navigation, team, from, to, weight)` runs one such query on a
  `GridNavigationBackend`, always on the managed pathfinder; the backend's own queries, the native pathfinder
  and the flow fields are unchanged. The overlay is never negative, so A* stays admissible.
- **Ticks and determinism.** `Update` runs at most once per `UpdateInterval` ticks (`IsDue`). There is no clock
  and no randomness; reads are in ascending packed ID or row-major order; the fade is a linear subtraction, so
  results do not depend on `pow` rounding across platforms.

Feeding: set `VisionManager.team_memory` to a configured `TeamMemoryBridge` (with the manager's
`team_count`). At each due step the manager hands it every tracked entity with a team, after the vision
compute, in one call of packed arrays. An entity's kind is its `memory_kind` property (0 without one); a
`BuildingEntity`, or an entity with `memory_permanent` true, is permanent. Simulation units are fed with
kind 0. Deaths are game events, so the game calls `report_death(id, position, vision.get_vision_grid())`
before the entity leaves vision; without it a seen death still clears on the next update, because the place
is visible and empty.

Presentation: `DangerMapOverlay2D` / `DangerMapOverlay3D` (`addons/cohors/debug/`) draw a team's danger cells
and a cross per sighting; they join the vision overlay group, so the debug dock toggles them. The `Minimap`
draws a hollow "last seen here" mark at each remembered enemy that is out of sight (`show_last_seen`).

Tests: `tests/csharp/TeamMemoryTest.cs` (seen, hidden, moved while hidden, place seen empty, seen dying,
unseen death, expiry and permanent sightings, interval, fading, falloff, extremes, the path overlay, two teams
with different knowledge, determinism) and `tests/gdscript/test_team_memory.gd` (the manager feed, the bridge,
`find_path`, the overlays, the minimap marks).

Cost: [performance/team-memory/report.md](performance/team-memory/report.md). With 1,000 entities in two
teams one update costs about 1.4 ms p50 in a Debug build, against about 21 ms for the vision compute it reads.
