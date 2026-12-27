# Development Sequence, Status, and Blocked Items

Status snapshot: **2026-12-22**. This file is the single place that answers *what is next, what is
blocked, and why*. Task scope lives in the per-milestone files; this file only orders them. Update the
Status column in the same PR that merges a task.

Legend: **Done** merged · **Ready** every dependency merged, can start now · **Blocked** waiting on
the listed tasks · **External** waiting on something outside the repository (see §Blockers) ·
**Cancelled** dropped by an owner decision; kept for the record.

## 1. Where we are

- Done:
  - M0-01: engine pinned to Godot 4.8 .NET (PR #124).
  - M0-06: this documentation consolidation.
  - M0-02: `Cohors.csproj` (`net10.0`) and the C# interop probe.
  - M0-03: CI on the pinned toolchain (.NET build, headless import, Windows and Linux exports; see
    `docs/ci.md`).
  - M0-12: the Godot project lives in `godot/`, the addon is `addons/cohors/` (ADR-024 amended).
  - M0-04: GdUnit4 6.2.3 for GDScript and GdUnit4Net for C#, run in CI (see `docs/testing.md`).
  - M0-07: plugin registration table `addons/cohors/plugin_types.gd`, empty until types land.
  - M0-08: spatial adapter C-03, `SpatialAdapter2D`/`SpatialAdapter3D` (see `docs/spatial.md`).
  - M0-05: benchmark harness and `BenchmarkReport` schema v1, C-20 (see `docs/benchmarks.md`).
  - M0-09: 2D sandbox `demo/sandbox/sandbox_2d.tscn` (unit placed through the spatial adapter).
  - M0-11: demo launcher (`demo/launcher.tscn`, main scene) built from per-folder `demo_entry.tres` files
    (discovered since #300); shared demo content in `demo/common/`; every listed scene boots headless in the tests.
  - M0-10: picking seam (`Picking.for_viewport`, 2D and 3D services, `PickingProfile` masks); the
    `Raycaster` autoload is gone. **M0 is complete.**
  - M0.5-01: reference workloads `reference_3d` (legacy Soldier units) and `reference_2d` (synthetic,
    benchmark-only `ReferenceActor2D`), parameterized by `--units`/`--seed`/`--run-index`, with a
    manifest in every report.
  - M0.5-02: baseline report `docs/performance/baseline/` (2D and 3D, 100–2,000 units, 3 runs each);
    navigation and physics dominate; 3D hits the physics catch-up spiral at 2,000 units.
  - M0.5-03: budgets approved unchanged and frozen with per-system shares and memory allowances;
    reference hardware recorded (`docs/performance/reference-hardware.md`); baseline misses at 1k/2k tick
    and 2k frame attributed to M2/M3/M4.
- M0.5-04 (CI performance gate) **cancelled** (owner decision, 2026-12-14): CI runs no benchmarks.
  **M0.5 is complete.**
- M1-01: `EntityId` (C-01) in GDScript (`int` + helpers) and C# (struct), shared JSON vectors; see
  `docs/identity.md`.
- M1-04: `GameEvent`, `GameEvents` (E-01..E-03 names), and the `EventChannel` Resource; see
  `docs/events.md`.
- M1-02: `EntityRegistry` node (one per world) assigns, reuses, and resolves IDs; in the 3D sandbox.
- M1-05: `ModuleSpec`, `ModuleRegistry` (duplicates, missing deps, cycles, backends; E-10), built-in
  module descriptions, and headless `validate_modules.gd` in CI; see `docs/modules.md`.
- M1-03: every `BaseEntity` (and the 2D sandbox unit) registers on ready and unregisters on exit;
  the registry emits E-01.
- M1-06: `BaseEntity.get_component(Type)` / `has_component(Type)` match by class and base class,
  never by node name; see `docs/components.md`.
- M1-08: `SelectionManager` keeps an insertion-ordered `EntityId` set, finds entities through the
  registry and picking seam, filters by entity team, and emits E-02; see `docs/selection.md`.
- M1-09: `Command`, per-team `CommandQueue`, pure `CommandValidator`; `CommandManager` picks on input
  only, dispatches to recorded IDs, and emits E-03; the `team_<n>_selected` groups and `call_group`
  dispatch are gone; see `docs/commands.md`.
- M1-10: `CameraController2D` (pan, zoom, edge scroll, map bounds) and the 2D sandbox selecting
  through the shared `SelectionManager`; see `docs/camera.md`.
- M1-11: the `Signals` autoload, the dead `RTSController` connections, and the unused demo controller
  and camera scripts are deleted; `RTSController` follows the selection and order channels; CI rejects
  `call_group` dispatch and `Signals.` references. **M1 is complete.**
- M2-01: `INavigationBackend` method contract (GDScript and C# `NavigationBackend` base),
  `NavigationProfile` with warnings, and a conformance suite over GDScript and C# fakes; see
  `docs/navigation.md`.
- M2-02: `NavmeshBackend3D`/`NavmeshBackend2D` (C#) over NavigationServer maps, no agent nodes; the
  contract now returns native packed paths that start at the (snapped) start point.
- M2-03: `NavigationWorld` (pure C#): chunked grid with cost, elevation, blocked flag, and per-chunk
  revision; versioned binary format and content hash.
- M2-08: native scaffold. `native/rts_core` (C++20, Catch2), the `cohors_native` GDExtension
  (godot-cpp 10.0.1, `api_version` 4.8; ADR-015 amended), a CI "Native core and extension" job; see
  `docs/native/README.md`.
- M2-04: `NavigationGridBaker` (`@tool`) bakes collision footprints and navigation geometry into a
  `NavigationGridResource`; deterministic hash, border/island blocking, size clamp; see
  `docs/navigation.md`.
- M2-05: `NavigationObstacleMap` (C#) and the `NavigationGridRuntime` node: block, unblock, or clear
  areas at runtime; one bump per changed chunk and one `chunks_changed` signal per call or batch.
- M2-06: `GridPathfinder` (A*/Dijkstra, integer costs, deterministic ties, expansion budget) and the
  `GridNavigationBackend` (C-07); `grid_pathfinding` micro-benchmark.
- M2-07: `FlowField` (reverse Dijkstra, per-cell direction, contributing-chunk dependencies) and the
  bounded LRU `FlowFieldCache`; `get_flow_direction(s)` on `GridNavigationBackend`;
  `flow_field_vs_astar` benchmark (crossover about 8 units).
- M2-09: `rts_core` grid and A*/Dijkstra in C++, the batched `CohorsGridPathfinder` adapter, and the
  `GridNavigationBackend.Implementation` switch (auto/managed/native); identical paths on 120
  generated grids; about 12× faster A*.
- M2-10: native flow fields (`rts_core::build_flow_field`, `CohorsFlowField` with packed batch
  sampling), the generic `FlowFieldCache<T>` shared by both implementations; build about 18× faster.
- M2-11: `NavigationGridOverlay2D`/`3D` debug overlays (cells, blocked, costs, chunks, flow, path,
  hover with revision and profile) with layer toggles and a draw budget; `demo/navigation/`.
- **M2 complete.**
- M3-01: the C-09 movement contract in pure C# (`SteeringStages` seek, arrive, separation,
  avoidance; `SteeringPipeline` with a fixed stage order; `MovementIntegrator`; `PathCursor`), the
  `MovementProfile` resource, and the packed batch `MovementBackend` node; see `docs/movement.md`.
- M3-06: the authorable `FormationLayout` Resource (line, grid, wedge, circle, custom) with C#
  slot generation (`FormationSlots`), validation warnings, and 2D/3D previews; `demo/formation/`.
- M3-03: `SpatialHash` (C#, C-10 `ISpatialIndex`): insert/update/remove/clear, inclusive radius
  queries ordered by (distance, ID) with a nearest-first result cap and reported totals, and a batch
  form; `SpatialHashIndex` GDScript facade over packed arrays; `spatial_hash` micro-benchmark; see
  `docs/spatial-index.md`.
- M3-02: `UnitEntity` and the new `UnitEntity2D` move through one `MovementSystem` per world
  (batched path queries on the navigation backend, the C# stages, one integration step) with a
  shared `UnitMover`; stuck prevention and facing smoothing are `MovementProfile` timers; no unit
  reads a `NavigationAgent`; `demo/movement/`.
- M3-08: the `MovementSystem` is the only movement owner; the demo `MoveState` only starts, stops
  (`UnitEntity.stop()`), and observes orders, and has no speed of its own; the unused
  `NavigationAgent3D` is gone from `base_unit.tscn`.
- M3-04: the C++ port of the spatial hash (`rts_core::SpatialHash`, the `CohorsSpatialHash`
  extension class, `NativeSpatialIndex`), selected by `SpatialHashIndex.Implementation` (auto,
  managed, native); equivalence tests against the C# backend on 120 generated cases, one boundary
  call per batch, and the `spatial_hash_backends` benchmark; see `docs/spatial-index.md`.
- M3-07: formation slot assignment (`FormationAssignment`, greedy by distance up to 64 units, a
  sweep above), and `CommandManager.formation`: a group move becomes one MOVE per slot with one
  recipient each, through the queue; the 3D sandbox orders a wedge. See `docs/formation.md`.
- M3-05: native steering kernels (`rts_core::compute_desired_velocities`, `CohorsSteering`): the
  whole desired-velocity pipeline of a batch in C++ in one call, equal to the C# stages within 1e-4;
  `MovementProfile.steering_backend` (auto/managed/native).
- M3-09: the 1,000-unit crowd stress demo (`demo/crowd/`, benchmarks `crowd_2d` and `crowd_3d`):
  all 1,000 units finish the choke-point route in 2D and 3D with native and C# steering; **the 1k tick
  p95 budget (8 ms) is missed** (12.5–18.3 ms on the build VM) by the per-unit GDScript layer, to be
  closed by M4-02/M4-04/M4-05; `NavigationAgent` is guarded out of the addon and demos. See
  `docs/performance/crowd/README.md`.
- M4-01: the `SimulationWorld` facade (C-12): fixed 30 Hz step with an external capped accumulator, five timed
  stages, a Node driver and a GDScript facade; see `docs/simulation.md`.
- M4-02 to M4-09: SoA entity storage and the single ID allocator (#184), the double-buffered
  `SnapshotBuffer` (#182), presentation adapters by `EntityId` (#186) and the MultiMesh backend (#189),
  selection and commands on snapshots and the spatial index (#187), determinism and replay tests
  (#185), the tick tier decision (ADR-028, #190), and the 5,000-unit demo and report (#193).
  **M4 is complete.**
- M5-01 to M5-05: grid vision in C# (#194) and C++ (#196), `VisionManager` on the backend with no
  per-unit nodes (#195), the minimap on IDs (#208), and 2D/3D parity tests and an overlay (#240).
  **M5 is complete.**
- M6-01 to M6-08: damage (#197), attack rules (#199), projectiles split into simulation and
  presentation (#198), economy (#200), production queues (#202), squads and abilities (#206), and the
  economy (#210) and combat (#317) feature demos. **M6 is complete.**
- M7-01 to M7-05: editor modules (#203), the debug dock (#201), the API reference, tutorials, and
  changelog (#244), the release pipeline (#204), and the 5k/10k report with the console decision (#205).
  Every M7 task is merged; the `0.1.0` release itself is not tagged yet (see the M7 completion
  checklist).
- Every task in §3 is Done or Cancelled; none is Ready or Blocked. The prototype has been replaced
  task by task with no compatibility layer (ADR-027). Post-plan work (M8–M11 feature tasks and the
  legacy issues in §7) is tracked on GitHub.

## 2. Phases

Milestones close in order. Inside a milestone, the rows are listed in a valid execution order; rows
with the same dependencies can run in parallel.

1. **Toolchain spine** — M0-02 → M0-03 → M0-12 → M0-04. Unblocks every other task.
2. **M0 parallel tracks** — benchmark harness (M0-05), plugin table (M0-07), and the dimension track
   M0-08 → M0-09 → M0-11 → M0-10.
3. **Baseline** — M0.5-01 → M0.5-03 (M0.5-04 cancelled). The prototype is measured *before* M1 changes it; M1-01 and
   M1-04 depend on M0.5-02.
4. **Contracts** — M1: identity spine (M1-01 → M1-02 → M1-03 → M1-06), events/modules (M1-04 → M1-05),
   then selection and commands by ID (M1-08 → M1-09 → M1-11, M1-10).
5. **Navigation** — M2: C# backends and grid in parallel with the native scaffold (M2-08 needs only
   M0); ports M2-09 → M2-10; overlays M2-11.
6. **Movement** — M3: C# movement replaces `NavigationAgent` (M3-02, M3-08); spatial hash and steering
   ports (M3-04, M3-05); formations (M3-06, M3-07); 1k crowd (M3-09).
7. **Simulation** — M4: `SimulationWorld`, single ID allocator, snapshots, presentation, 5k report;
   M4-08 is the only remaining measurement-driven tier decision.
8. **Vision** — M5: grid vision C# → C++, prototype per-unit vision deleted in M5-03.
9. **Gameplay** — M6: combat, economy, production, squads/abilities replace the prototype components;
   two feature demos.
10. **Editor and release** — M7: editor modules, debug dock, docs pass, `0.1.0` release, 5k/10k report.

Critical path (longest dependency chain):
M0-01 → M0-02 → M0-03 → M0-04 → M0-08 → M0-09 → M0-11 → M0.5-01 → M0.5-02 → M1-01 → M1-02 → M1-03 →
M1-06 → M1-08 → M1-09 → M4-01 → M4-02 → M4-03 → M4-04 → M4-06 → M5-03 → M5-04 → M5-05 → M7-02.

## 3. Task order and status

### M0

| # | Task | Issue | Depends on | Status |
|---|---|---|---|---|
| 1 | **M0-01** Pin the engine and align project configuration | #52 | — | Done |
| 2 | **M0-06** Reconcile documentation with the real directory tree | #57 | — | Done |
| 3 | **M0-02** Add the C# project and an interop probe | #53 | M0-01 | Done |
| 4 | **M0-03** Make CI build .NET, import headless, and export desktop | #54 | M0-02 | Done |
| 4a | **M0-12** Split the monorepo: Godot project into `godot/`, addon renamed to `addons/cohors/` | #133 | M0-03 | Done |
| 5 | **M0-04** Add GdUnit4 for GDScript and C# with smoke tests | #55 | M0-03 | Done |
| 6 | **M0-05** Add the benchmark harness skeleton | #56 | M0-03 | Done |
| 7 | **M0-07** Add the plugin type-registration scaffold | #58 | M0-04 | Done |
| 8 | **M0-08** Add the spatial adapter contract with 2D and 3D implementations | #59 | M0-04 | Done |
| 9 | **M0-09** Add the 2D demo skeleton | #60 | M0-08 | Done |
| 10 | **M0-11** Reorganize the demo into feature scenes and a launcher | #139 | M0-04, M0-09 | Done |
| 11 | **M0-10** Add the dimension-aware input and raycast seam | #61 | M0-08, M0-11 | Done |

### M0.5

| # | Task | Issue | Depends on | Status |
|---|---|---|---|---|
| 1 | **M0.5-01** Add the reference workload scenes for 2D and 3D | #62 | M0-05, M0-11 | Done |
| 2 | **M0.5-02** Capture baseline frame, tick, system, memory, and GC metrics | #63 | M0.5-01 | Done |
| 3 | **M0.5-03** Freeze budgets and record the reference hardware | #64 | M0.5-02 | Done |
| 4 | ~~**M0.5-04** Add a non-blocking performance gate to CI~~ | #65 | M0.5-03 | Cancelled |

### M1

| # | Task | Issue | Depends on | Status |
|---|---|---|---|---|
| 1 | **M1-01** Add `EntityId` with GDScript and C# equivalence tests | #66 | M0-04, M0.5-02 | Done |
| 2 | **M1-04** Add `GameEvent`, `EventChannel`, and the first domain events | #69 | M0-04, M0.5-02 | Done |
| 3 | **M1-02** Add the `EntityRegistry` service | #67 | M1-01 | Done |
| 4 | **M1-05** Add `ModuleSpec` and `ModuleRegistry` with validation | #70 | M1-04 | Done |
| 5 | **M1-03** Integrate `EntityId` into `BaseEntity` | #68 | M1-02 | Done |
| 6 | **M1-06** Add typed component access to `BaseEntity` | #71 | M1-03 | Done |
| 7 | **M1-08** Move selection to `EntityId` and emit selection events | #73 | M1-03, M1-04, M1-06, M0-10 | Done |
| 8 | **M1-09** Add the command queue, command resource, and validator seam | #74 | M1-04, M1-08 | Done |
| 9 | **M1-10** Add 2D camera and 2D/3D selection integration | #75 | M1-08 | Done |
| 10 | **M1-11** Remove the `Signals` autoload and dead controller wiring | #76 | M1-09 | Done |

### M2

| # | Task | Issue | Depends on | Status |
|---|---|---|---|---|
| 1 | **M2-01** Add the navigation backend contract and `NavigationProfile` | #77 | M0-04 | Done |
| 2 | **M2-03** Add the chunked `NavigationWorld` grid data model | #79 | M0-04 | Done |
| 3 | **M2-08** Add the native scaffold: CMake, godot-cpp, GDExtension, Catch2 | #84 | M0-03, M0-04 | Done |
| 4 | **M2-02** Add the Godot navmesh backends for 2D and 3D | #78 | M2-01 | Done |
| 5 | **M2-04** Add the editor grid bake from collision and navmesh | #80 | M2-03 | Done |
| 6 | **M2-05** Add runtime per-chunk obstacle updates | #81 | M2-03 | Done |
| 7 | **M2-06** Add A* and Dijkstra over the grid, C# interim | #82 | M2-01, M2-03 | Done |
| 8 | **M2-07** Add the flow field and cache, C# interim | #83 | M2-06 | Done |
| 9 | **M2-09** Port A* and Dijkstra to C++ with equivalence tests | #85 | M2-06, M2-08 | Done |
| 10 | **M2-10** Port the flow field to C++ with batch queries and a benchmark | #86 | M2-07, M2-09 | Done |
| 11 | **M2-11** Add navigation debug overlays for 2D and 3D | #87 | M2-04, M2-07 | Done |

### M3

| # | Task | Issue | Depends on | Status |
|---|---|---|---|---|
| 1 | **M3-01** Add the movement backend and steering stages | #88 | M0-04 | Done |
| 2 | **M3-06** Add `FormationLayout` as an authorable Resource | #93 | M0-04 | Done |
| 3 | **M3-03** Add the spatial hash with batch queries, C# interim | #90 | M1-01 | Done |
| 4 | **M3-04** Port the spatial hash to C++ with equivalence tests | #91 | M2-08, M3-03 | Done |
| 5 | **M3-02** Integrate C# movement into `UnitEntity` | #89 | M3-01, M2-02, M1-03 | Done |
| 6 | **M3-05** Add native steering and avoidance kernels | #92 | M3-01, M3-04, M2-10 | Done |
| 7 | **M3-08** Remove the duplicate movement path | #95 | M3-02 | Done |
| 8 | **M3-07** Add group formation slot assignment | #94 | M3-06, M3-02, M1-09 | Done |
| 9 | **M3-09** Add the 1,000-unit crowd stress demo for 2D and 3D | #122 | M3-05, M3-07, M3-08, M0.5-03 | Done |

### M4

| # | Task | Issue | Depends on | Status |
|---|---|---|---|---|
| 1 | **M4-01** Add the `SimulationWorld` facade with a fixed tick | #96 | M1-01, M1-09, M3-02, M2-07 | Done |
| 2 | **M4-02** Add SoA entity storage and the ID allocator | #97 | M4-01, M1-02 | Done |
| 3 | **M4-03** Add the double-buffered `SnapshotBuffer` with dirty IDs | #98 | M4-02 | Done |
| 4 | **M4-07** Add determinism-friendly rules and replay tests | #102 | M4-01, M4-02 | Done |
| 5 | **M4-04** Add presentation adapters by `EntityId` | #99 | M4-03, M1-03 | Done |
| 6 | **M4-05** Add the MultiMesh presentation backend for 2D and 3D | #100 | M4-04 | Done |
| 7 | **M4-06** Move selection and commands onto snapshots and the spatial index | #101 | M4-04, M1-08, M1-09, M3-03 | Done |
| 8 | **M4-08** Decide the tick tier from measurement, and record it | #103 | M4-03, M4-05, M0.5-03 | Done |
| 9 | **M4-09** Add the 5,000-unit demo and performance report for 2D and 3D | #104 | M4-05, M4-06, M4-07, M4-08 | Done |

### M5

| # | Task | Issue | Depends on | Status |
|---|---|---|---|---|
| 1 | **M5-01** Add the vision backend with grid visibility, C# interim | #105 | M2-03, M1-03 | Done |
| 2 | **M5-02** Port grid visibility to C++ with equivalence tests | #106 | M2-08, M5-01 | Done |
| 3 | **M5-03** Move `VisionManager` onto the backend and remove per-unit nodes | #107 | M5-01, M4-06 | Done |
| 4 | **M5-04** Move the minimap to IDs and the vision backend | #108 | M5-03 | Done |
| 5 | **M5-05** Add 2D/3D vision parity tests and an overlay | #109 | M5-03, M5-04 | Done |

### M6

| # | Task | Issue | Depends on | Status |
|---|---|---|---|---|
| 1 | **M6-04** Add the resource economy and collectable module | #113 | M1-04, M1-06 | Done |
| 2 | **M6-01** Add the damage model and damageable component in C# | #110 | M1-04, M1-06, M4-01 | Done |
| 3 | **M6-05** Add construction and production queues as a module | #114 | M6-04, M1-04, M4-01 | Done |
| 4 | **M6-02** Add attack, targeting, and range rules in C# | #111 | M6-01, M3-03 | Done |
| 5 | **M6-07** Add the economy and production feature demo in 2D and 3D | #116 | M6-04, M6-05 | Done |
| 6 | **M6-06** Add minimal squads and abilities | #115 | M6-02, M6-04, M3-07 | Done |
| 7 | **M6-03** Split projectiles into simulation and presentation in 2D and 3D | #112 | M6-02, M4-04 | Done |
| 8 | **M6-08** Add the combat and squads feature demo in 2D and 3D | #307 | M6-02, M6-03, M6-06 | Done |

### M7

| # | Task | Issue | Depends on | Status |
|---|---|---|---|---|
| 1 | **M7-01** Add editor module registration, inspectors, and validation | #117 | M0-07, M1-05, M2-01, M3-06 | Done |
| 2 | **M7-03** Write the API reference, tutorials, and changelog | #119 | M6-07 | Done |
| 3 | **M7-04** Add the release pipeline and the `0.x` Asset Library package | #120 | M7-03 | Done |
| 4 | **M7-02** Add the debug dock and profiler overlays | #118 | M2-11, M3-05, M5-05 | Done |
| 5 | **M7-05** Publish the 5k/10k report and the console validation decision | #121 | M4-09, M7-04 | Done |

Retired: **M1-07** (#72) — prototype combat fixes; superseded by M6-01/M6-02 (ADR-027).

## 4. Dependency graph

```mermaid
flowchart LR
  subgraph M0["M0"]
    M0_01["M0-01"]
    M0_02["M0-02"]
    M0_03["M0-03"]
    M0_04["M0-04"]
    M0_05["M0-05"]
    M0_06["M0-06"]
    M0_07["M0-07"]
    M0_08["M0-08"]
    M0_09["M0-09"]
    M0_10["M0-10"]
    M0_11["M0-11"]
    M0_12["M0-12"]
  end
  subgraph M0_5["M0.5"]
    M0_5_01["M0.5-01"]
    M0_5_02["M0.5-02"]
    M0_5_03["M0.5-03"]
    M0_5_04["M0.5-04"]
  end
  subgraph M1["M1"]
    M1_01["M1-01"]
    M1_02["M1-02"]
    M1_03["M1-03"]
    M1_04["M1-04"]
    M1_05["M1-05"]
    M1_06["M1-06"]
    M1_08["M1-08"]
    M1_09["M1-09"]
    M1_10["M1-10"]
    M1_11["M1-11"]
  end
  subgraph M2["M2"]
    M2_01["M2-01"]
    M2_02["M2-02"]
    M2_03["M2-03"]
    M2_04["M2-04"]
    M2_05["M2-05"]
    M2_06["M2-06"]
    M2_07["M2-07"]
    M2_08["M2-08"]
    M2_09["M2-09"]
    M2_10["M2-10"]
    M2_11["M2-11"]
  end
  subgraph M3["M3"]
    M3_01["M3-01"]
    M3_02["M3-02"]
    M3_03["M3-03"]
    M3_04["M3-04"]
    M3_05["M3-05"]
    M3_06["M3-06"]
    M3_07["M3-07"]
    M3_08["M3-08"]
    M3_09["M3-09"]
  end
  subgraph M4["M4"]
    M4_01["M4-01"]
    M4_02["M4-02"]
    M4_03["M4-03"]
    M4_04["M4-04"]
    M4_05["M4-05"]
    M4_06["M4-06"]
    M4_07["M4-07"]
    M4_08["M4-08"]
    M4_09["M4-09"]
  end
  subgraph M5["M5"]
    M5_01["M5-01"]
    M5_02["M5-02"]
    M5_03["M5-03"]
    M5_04["M5-04"]
    M5_05["M5-05"]
  end
  subgraph M6["M6"]
    M6_01["M6-01"]
    M6_02["M6-02"]
    M6_03["M6-03"]
    M6_04["M6-04"]
    M6_05["M6-05"]
    M6_06["M6-06"]
    M6_07["M6-07"]
    M6_08["M6-08"]
  end
  subgraph M7["M7"]
    M7_01["M7-01"]
    M7_02["M7-02"]
    M7_03["M7-03"]
    M7_04["M7-04"]
    M7_05["M7-05"]
  end
  M0_01 --> M0_02
  M0_02 --> M0_03
  M0_03 --> M0_04
  M0_03 --> M0_12
  M0_03 --> M0_05
  M0_04 --> M0_07
  M0_04 --> M0_08
  M0_08 --> M0_09
  M0_08 --> M0_10
  M0_11 --> M0_10
  M0_04 --> M0_11
  M0_09 --> M0_11
  M0_05 --> M0_5_01
  M0_11 --> M0_5_01
  M0_5_01 --> M0_5_02
  M0_5_02 --> M0_5_03
  M0_5_03 --> M0_5_04
  M0_04 --> M1_01
  M0_5_02 --> M1_01
  M1_01 --> M1_02
  M1_02 --> M1_03
  M0_04 --> M1_04
  M0_5_02 --> M1_04
  M1_04 --> M1_05
  M1_03 --> M1_06
  M1_03 --> M1_08
  M1_04 --> M1_08
  M1_06 --> M1_08
  M0_10 --> M1_08
  M1_04 --> M1_09
  M1_08 --> M1_09
  M1_08 --> M1_10
  M1_09 --> M1_11
  M0_04 --> M2_01
  M2_01 --> M2_02
  M0_04 --> M2_03
  M2_03 --> M2_04
  M2_03 --> M2_05
  M2_01 --> M2_06
  M2_03 --> M2_06
  M2_06 --> M2_07
  M0_03 --> M2_08
  M0_04 --> M2_08
  M2_06 --> M2_09
  M2_08 --> M2_09
  M2_07 --> M2_10
  M2_09 --> M2_10
  M2_04 --> M2_11
  M2_07 --> M2_11
  M0_04 --> M3_01
  M3_01 --> M3_02
  M2_02 --> M3_02
  M1_03 --> M3_02
  M1_01 --> M3_03
  M2_08 --> M3_04
  M3_03 --> M3_04
  M3_01 --> M3_05
  M3_04 --> M3_05
  M2_10 --> M3_05
  M0_04 --> M3_06
  M3_06 --> M3_07
  M3_02 --> M3_07
  M1_09 --> M3_07
  M3_02 --> M3_08
  M3_05 --> M3_09
  M3_07 --> M3_09
  M3_08 --> M3_09
  M0_5_03 --> M3_09
  M1_01 --> M4_01
  M1_09 --> M4_01
  M3_02 --> M4_01
  M2_07 --> M4_01
  M4_01 --> M4_02
  M1_02 --> M4_02
  M4_02 --> M4_03
  M4_03 --> M4_04
  M1_03 --> M4_04
  M4_04 --> M4_05
  M4_04 --> M4_06
  M1_08 --> M4_06
  M1_09 --> M4_06
  M3_03 --> M4_06
  M4_01 --> M4_07
  M4_02 --> M4_07
  M4_03 --> M4_08
  M4_05 --> M4_08
  M0_5_03 --> M4_08
  M4_05 --> M4_09
  M4_06 --> M4_09
  M4_07 --> M4_09
  M4_08 --> M4_09
  M2_03 --> M5_01
  M1_03 --> M5_01
  M2_08 --> M5_02
  M5_01 --> M5_02
  M5_01 --> M5_03
  M4_06 --> M5_03
  M5_03 --> M5_04
  M5_03 --> M5_05
  M5_04 --> M5_05
  M1_04 --> M6_01
  M1_06 --> M6_01
  M4_01 --> M6_01
  M6_01 --> M6_02
  M3_03 --> M6_02
  M6_02 --> M6_03
  M4_04 --> M6_03
  M1_04 --> M6_04
  M1_06 --> M6_04
  M6_04 --> M6_05
  M1_04 --> M6_05
  M4_01 --> M6_05
  M6_02 --> M6_06
  M6_04 --> M6_06
  M3_07 --> M6_06
  M6_04 --> M6_07
  M6_05 --> M6_07
  M6_02 --> M6_08
  M6_03 --> M6_08
  M6_06 --> M6_08
  M0_07 --> M7_01
  M1_05 --> M7_01
  M2_01 --> M7_01
  M3_06 --> M7_01
  M2_11 --> M7_02
  M3_05 --> M7_02
  M5_05 --> M7_02
  M6_07 --> M7_03
  M7_03 --> M7_04
  M4_09 --> M7_05
  M7_04 --> M7_05
  classDef done fill:#d1fadf,stroke:#12b76a;
  classDef ready fill:#dbeafe,stroke:#2563eb;
  classDef cancelled fill:#f2f4f7,stroke:#98a2b3,stroke-dasharray: 4 3;
  class M0_01,M0_06,M0_02,M0_03,M0_12,M0_04,M0_05,M0_07,M0_08,M0_09,M0_11,M0_10,M0_5_01,M0_5_02,M0_5_03,M1_01,M1_04,M1_02,M1_05,M1_03,M1_06,M1_08,M1_09,M1_10,M1_11,M2_01,M2_03,M2_08,M2_02,M2_04,M2_05,M2_06,M2_07,M2_09,M2_10,M2_11,M3_01,M3_06,M3_03,M3_04,M3_02,M3_05,M3_08,M3_07,M3_09,M4_01,M4_02,M4_03,M4_07,M4_04,M4_05,M4_06,M4_08,M4_09,M5_01,M5_02,M5_03,M5_04,M5_05,M6_04,M6_01,M6_05,M6_02,M6_07,M6_06,M6_03,M6_08,M7_01,M7_03,M7_04,M7_02,M7_05 done;
  class M0_5_04 cancelled;
```

## 5. Blockers, gates, and decisions

External or decision gates that can stop a task even when its dependencies are merged:

| Gate | Affects | Kind | Resolution path |
|---|---|---|---|
| No official CI image for Godot 4.8 .NET | M0-03 | Technical | Scripted download of the pinned editor/templates with the ADR-015 checksums |
| GdUnit4 support for Godot 4.8 and C# | M0-04 | Technical | Verify first; fallback is GdUnit4 for GDScript plus `dotnet test` for pure C# |
| godot-cpp revision matching Godot 4.8 | M2-08 and every C++ port | Technical | Resolved in M2-08: godot-cpp 10.0.1 with `api_version` 4.8 (ADR-015 amended) |
| Owner approval of budgets and reference hardware | M0.5-03 → everything that reports against budgets | Decision | Owner signs off the values written into `plan/10` |
| Tick/storage tier | M4-08 | Decision | Owner accepts the measured recommendation |
| macOS signing and notarization | M7-04 (macOS artifact) | External | Apple developer account; ship Windows/Linux first if missing |
| Console dev kits and vendor SDK access | M7-05 (console decision) | External | No console claim without evidence (ADR-022) |
| Future of the prototype `StateMachine` | #21, M3-08 | Decision | Resolved in #21: kept as a light-tier utility (transition data, current/previous state names); no transition table or C# port |

## 6. Demos

Demos are **technical feature scenes, not games**. Each feature folder holds a 2D scene, a 3D scene,
a README (what to look at, controls), and a headless smoke test; `demo/launcher.tscn` lists them.
Benchmark workloads live in `benchmarks/`, not `demo/`.

| Folder | Shows | Delivered by |
|---|---|---|
| `demo/sandbox/` | spatial adapter, camera, input seam; click/box selection, control groups, ID-based orders | M0-09, M0-11, M0-10; selection M1-10 |
| `demo/navigation/` | grid, costs, chunks, flow arrows and A* paths in a debug overlay | M2-11 |
| `demo/formation/` | line, grid, wedge and circle `FormationLayout` slots | M3-06 |
| `demo/movement/` | units follow grid paths through one `MovementSystem` with the C# steering stages; a slow and a root through the `movement_speed` attribute; its `MapDefinition` (`movement_map.tres`) | M3-02, #342, #404 |
| `demo/crowd/` | 1,000 units through a choke point, C# vs C++ steering | M3-09 |
| `demo/presentation/` | a node-based visual bound to an `EntityId`, driven by a fake snapshot | M4-04 |
| `demo/multimesh/` | 1,000 units rendered from snapshots through one MultiMesh | M4-05 |
| `demo/simulation/` | 5,000 units from snapshots, MultiMesh, selection by ID and batched orders; waypoints, attack-move (A + right click) and hold (H) | M4-09, #311, #340 |
| `demo/vision/` | grid fog, walls, facing cone, explored vs visible cells, overlay | M5-03 → M5-05 |
| `demo/projectiles/` | instant, travelling and arcing projectiles resolved in 3D in the simulation, against a ground target and an aircraft | M6-03; own folder #318; #353 |
| `demo/base_builder/` | place a building, harvest, queue a unit and produce it; a population counter that holds the third unit; exit cell and rally point | M6-07, #343, #344 |
| `demo/combat/` | squads, attacks, projectiles, abilities; an arcing shell with area damage; idle units that acquire targets by stance; debris and ground marks where units fall | M6-08, #341, #339, #377 |
| `demo/harvesting/` | collectors gather from nodes and deliver to drop-offs as harvest tasks | M8-03 (#292) |
| `demo/construction/` | placement preview/commit, builder work, cancellation, host-spawned buildings; C&C build sidebar with ghost placement | M8-04 (#283), #14 |
| `demo/line_of_fire/` | a wall blocks a shot until it is destroyed; batched line-of-fire queries | M8-08; own folder M6-08 |
| `demo/cover/` | directional cover from light and heavy walls, terrain tags | M8-09 |
| `demo/cover_positions/` | a squad finds, claims and re-checks positions in cover behind low walls; a flanked unit moves | #452 |
| `demo/downed/` | a turret puts soldiers down; a medic rescues two, the third bleeds out with the kill for the turret | #455 |
| `demo/squads/` | squads and individual units on one shared squad registry | M9-01 |
| `demo/teams/` | two teams with a doctrine each: passive modifier and strategic ability, no commander entity | M10-04 |
| `demo/domains/` | ground, water and air units on their own grid backends, with domain connectors; a ridge, a lake and a structure for the game test matrix; its `MapDefinition` (`domains_map.tres`) with ground, water and air grids | M11-01 (#297), #346, #404 |
| `demo/control_points/` | a sample objective mode: capture, contest and neutralize three control points | M11-02 (#295) |
| `demo/path_scatter/` | `PathScatter3D` map authoring: fence posts and seeded trees along `Path3D`s, ground snap | #46 |
| `demo/area_scatter/` | `AreaScatter3D` map authoring: seeded MultiMesh grass, bushes and rocks over an area, noise mask, exclusions, walkable/blocked navigation cells, cover cleared under a building | #379 |

The prototype scene became `demo/sandbox/sandbox_3d.tscn` in M0-11 and is reduced to the sandbox
purpose as later tasks move each feature into its own folder. A task that adds a demo folder adds its
own `demo/<feature>/demo_entry.tres` (a `DemoEntry` with title, summary, description, category,
controls, `order` and the 2D/3D scene paths, optionally tags and a thumbnail, #489); the launcher discovers it and the boot test then covers it (#300). It touches no shared
file other than a row in the table above; pick an unused `order` (existing demos use steps of 10).
`tools/planning/check-sequence.sh` checks that the table and the `demo_entry.tres` folders match
(#332).

## 7. Legacy issues

| Issue | Decision |
|---|---|
| #1 About Cohors | Informational; keep pinned. Not a task. |
| #14 C&C-style build UI | Out of scope: demos are not games and the framework ships no game UI. Close as not planned. |
| #21 StateMachine transition parameters | Done in #21: `state_transitioned` carries optional `StateData`; `get_current_state_name()` and `get_previous_state_name()`. |
| #46 Path3D node-placement map tool | Editor content tool; post-`0.1.0` backlog. |
| #48 Duplicated unit does not move | Not reproducible: a Collector duplicated from `soldier.tscn` (cylinder mesh and collider, shared or unique movement profile) walks to its order in `test_unit_movement.gd`; the units tutorial has a "My new unit does not move" checklist. Close with a pointer to it. |

## 8. GitHub sync (pending)

These changes make GitHub match this folder. They are not applied yet.

1. ~~Close #57 (M0-06) and #126~~ (done: #57 closed, #126 closed as superseded on 2026-12-14); close PRs #127, #128, #129 as superseded.
2. ~~Close #72 (M1-07) as superseded by M6-01/M6-02~~ (done 2026-12-14).
3. ~~Create the issue for **M6-08**~~ (done: #307; M0-11 is #139); retitle #116 to the M6-07 title and #58 to the new M0-07
   title.
4. Replace the bodies of every task whose text changed on 2026-12-14 (M0-06, M0-07, M0-08, M0-09,
   M0-10, M0.5-01, M1-01, M1-03, M1-04, M1-06, M1-08, M1-09, M1-10, M1-11, M2-01, M2-03, M2-08, M3-01,
   M3-02, M3-03, M3-06, M3-08, M3-09, M4-02, M4-08, M5-03, M5-05, M6-01, M6-02, M6-04, M6-05, M6-07,
   M7-03) with the canonical text.
5. Mirror every `Depends on` as a native blocked-by link.
6. Fix tier labels to match the Tier column of the task maps. 17 issues disagree on 2026-12-14:
   #59, #61, #67, #68, #69, #70, #71, #74, #78, #81, #93, #99, #100, #103, #107, #113, #114 (and
   #116 after the M6-07 change).
7. Rename the `compatibility` label to `legacy-removal`.
8. Mark the 2026-12-12 bulk refinement comments as superseded (execution README §11).
9. Apply the §7 legacy-issue decisions.
