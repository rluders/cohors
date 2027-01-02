# Benchmarks

The benchmark harness (M0-05, contract C-20) runs one scenario headless on real engine frames and
writes a machine-readable report plus a Markdown rendering. Reference workloads (M0.5-01), baselines
(M0.5-02), and budgets (M0.5-03) build on it.

## Run

```sh
godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
  --scenario smoke_empty_ticks [--out DIR] [--seed N] [--warmup N] [--frames N] [--runs N] \
  [--units N] [--run-index N] [--steering auto|managed|native] [--variant unbound|bound]
```

- `--scenario <id>` loads `res://benchmarks/scenarios/<id>.gd`; `--scenario-path <res://…>` loads any
  script (tests use it for fixtures).
- `--units`, `--run-index`, `--steering` and `--variant` (the crowd scenarios) are passed to the scenario's optional `configure(options) -> String`
  (`unit_count`, `run_index`, `steering`, `variant`); a scenario without `configure` rejects them (exit 2).
- `--warmup` (default 30) frames per run are discarded; `--frames` (default 300) are measured;
  `--runs` (default 1) repeats setup → measure → teardown and pools the samples.
- Output: `DIR/report.json` and `DIR/report.md`. Default `DIR` is `user://benchmarks/<id>/`
  (on Linux `~/.local/share/godot/app_userdata/Cohors/benchmarks/<id>/`).
- Exit code: `0` scenario ran and the report is valid, `1` scenario failed or the report is invalid,
  `2` bad arguments or missing scenario.

CI runs no benchmarks (owner decision, 2026-12-14; M0.5-04 cancelled): shared runners are noisy,
headless runs have no renderer, and neither compares to the reference hardware. GdUnit tests cover the
harness, the report schema, and the reference scenarios for correctness. Performance is measured
locally on the [reference hardware](performance/reference-hardware.md). The smoke scenario measures
harness overhead only.

Headless, the runner sets `OS.low_processor_usage_mode_sleep_usec = 0`. Otherwise the engine sleeps
about 6.9 ms every frame because no window can draw, and frame time would measure that sleep.

## Scenario contract — `IBenchmarkScenario` (C-20)

A method set, checked by `BenchmarkScenarioContract.missing_methods()`, so GDScript, C#, and
native-backed scenarios can conform:

| Method | Meaning |
|---|---|
| `get_id() -> String` | stable scenario ID |
| `get_dimension() -> String` | `"2d"`, `"3d"`, or `"none"` |
| `get_unit_count() -> int` | simulated units (0 for synthetic scenarios) |
| `setup(root: Node, seed: int) -> String` | build under `root`; `""` or the error |
| `tick() -> String` | advance the simulation one fixed step; `""` or the error |
| `get_system_timings() -> Dictionary` | `{system: usec in the last tick}`; may be empty |
| `teardown()` | free what `setup` created |
| *optional* `configure(options: Dictionary) -> String` | apply runner options before `setup` |
| *optional* `get_manifest() -> Dictionary` | workload manifest; copied into the report as `manifest` |

Each frame the harness awaits the next process frame, records the interval since the previous frame
(**frame time**), then times `tick()` (**simulation tick time**). Both use `Time.get_ticks_usec()`
(monotonic). Frame and tick are separate fields and are never summed. Percentiles are nearest-rank.

## Reference workloads (M0.5-01)

| Scenario | Workload | Units | Navigation |
|---|---|---|---|
| `reference_3d` | **3D**: the demo `Soldier` scene, current `UnitEntity` movement code (the `MovementSystem` since M3-02; the workload id stays `legacy_3d`) | `--units` (100–2,000 measured; max 5,000) | `NavmeshBackend3D` paths since M3-02; the baseline used `NavigationAgent3D` per unit with avoidance on |
| `reference_2d` | **synthetic 2D**: benchmark-only `ReferenceActor2D` mirroring the `UnitEntity` + `Soldier` movement math | same | `NavigationAgent2D` per unit, avoidance on |

Micro-benchmarks:

| Scenario | Workload | Reports |
|---|---|---|
| `grid_pathfinding` (M2-06) | seeded 128×128 grid with walls and costed patches; 8 random queries per tick through `GridNavigationBackend`, A* then Dijkstra | `astar_query`, `dijkstra_query` (ms per query); `astar_expanded`, `dijkstra_expanded` (expanded cells ÷ 1000) |
| `grid_pathfinding_backends` (M2-09) | the `grid_pathfinding` map and queries through the C# and the C++ search on the same backend (needs the extension) | `managed_astar`, `native_astar`, `managed_dijkstra`, `native_dijkstra` (ms per query) |
| `flow_field_backends` (M2-10) | same map; per tick one goal, the C# and the C++ field: a cold build, then one batched sample per group of 100–2,000 units (needs the extension) | `managed_build`, `native_build`, `managed_sample_nNNNN`, `native_sample_nNNNN` (ms) |
| `spatial_hash` (M3-03) | the C# `SpatialHashIndex` at 100–2,000 units at constant density; per tick every unit moves, then one position batch and one neighbour batch over every unit; plus 2,000 units in 8 dense clusters | `update_nNNNN`, `query_nNNNN`, `clustered_query_n2000` (ms per batch); the manifest has `index_memory_bytes` per unit count; see [spatial-index.md](spatial-index.md) |
| `spatial_hash_backends` (M3-04) | the `spatial_hash` workload at 1,000 and 2,000 units through the C# and the C++ backend of `SpatialHashIndex` (needs the extension); setup checks that both return identical rows | `<backend>_build_nNNNN`, `<backend>_update_nNNNN`, `<backend>_query_nNNNN` for `managed` and `native` (ms per batch); the manifest has `index_memory_bytes` per backend and count and `identical`; see [spatial-index.md](spatial-index.md#benchmark) |
| `entity_storage` (M4-02) | the C# SoA `EntityStorage` at 1,000, 5,000, and 10,000 units; per tick one batch integration over every unit | `integrate_nNNNNN` (ms per batch); the manifest has `storage_capacity`, `storage_memory_bytes`, and `within_budget_at_10k`; see [entity-storage.md](entity-storage.md) |
| `attribute_evaluation` (M10-01) | the C# `AttributeSet` at 1,000, 5,000, and 10,000 units; per tick a 10 % modifier churn, a cache refresh, and a batch evaluation of four attributes | `churn_nNNNNN`, `recompute_nNNNNN`, `evaluate_nNNNNN` (ms per phase); the manifest has `modifier_counts`; see [attributes.md](attributes.md) |
| `vision_grid` (M5-01) | the C# `GridVisionBackend` at 100, 500, and 1,000 viewers on a 256 × 256 grid with scattered walls and two teams; per tick every viewer moves, then one batched update plus one Compute | `step_nNNNN` (ms per tick); the manifest has `viewer_counts`, `grid_width`, `grid_height`, and `changed_cells_last_tick`; see [vision.md](vision.md) |
| `vision_grid_backends` (M5-02) | the `vision_grid` workload (same seed, walls, and movement) through the C# `GridVisionBackend` and the C++ `CohorsVision` (needs the extension); teardown compares the visible cells of both teams | `step_<backend>_nNNNN` for `managed` and `native` (ms per tick); the manifest has `identical_visible_cells` and `native_memory_bytes`; see [vision.md](vision.md#native-backend-m5-02) |
| `target_acquisition` (#339) | the C# `TargetAcquisition` at 2,000 aggressive units (1,000 per team) at constant density, a 30-unit acquisition radius; per tick every unit drifts and the spatial hash takes one position batch, then every unit updates once with the default scan interval (10 ticks) and, in a second set, with a scan every tick; every 25th tick each unit's target dies | `move_n2000`, `update_n2000`, `update_every_tick_n2000` (ms per phase); the manifest has `scans` and `scans_every_tick`; see [combat.md](combat.md#target-acquisition-and-stances-339) |
| `fog_presentation` (#313) | a `VisionManager` on a 256 × 256 map with 64 viewers and the 3D `FogOfWar` overlay under a top-down camera; the viewers move one cell every 10 ticks, so most frames have no vision change; the scenario steps the manager itself | `vision_step` and its split `vision_step_change` / `vision_step_idle` (ms per step, fog repaint and upload included), `gpu_render` (root viewport plus every SubViewport, 0 headless); the manifest has `always_updating_subviewports` and `fog_uploads`; see [vision.md](vision.md#fog-presentation-313) |
| `battlefield_marks_3d` / `battlefield_marks_2d` (#377) | a `BattlefieldMarks3D` (or `2D`) with its default pools (24 bursts of 12 pieces, 64 marks) while 50 entities are destroyed every second, without pause, so the pools stay full; 1/60 s steps, and the scenario advances the presenter itself | `marks_events` (the tick's `ENTITY_DESTROYED` emits), `marks_advance` (one `advance`), `marks_total` (ms per tick); the manifest has the deaths, the pools and the node count before and after; see [performance/battlefield-marks](performance/battlefield-marks/report.md) |
| `vision_height` (#352) | a `VisionManager` with the height-aware policy, 2,000 node units of two teams (every fifth an aircraft at 10 m) on a 40 × 40 grid with a ridge of top 8 m; the scenario steps the manager three times per tick: nothing moved, every unit moved inside its cell, every unit moved one cell | `vision_step_still`, `vision_step_in_cell`, `vision_step_cross` (ms per step, feed, compute and fog included); the manifest has the map, unit and ridge settings; see [vision.md](vision.md#height-aware-line-of-sight-m8-07) |
| `simulation_tick` (M4-08) | one `SimulationWorld` with grid navigation at 1,000, 2,000, 5,000, and 10,000 units (M7-05; above 5,000 the start block is denser, see [performance/scale](performance/scale/README.md)), a rotating 1/60 of the units re-ordered every tick, and a `SnapshotBuffer` write per tick; no rendering | `<stage>_nNNNNN` (ms): `commands`, `navigation_intent`, `steering`, `movement`, `post_step`, `snapshot`, `total`; see [performance/tick-tier](performance/tick-tier/README.md) |
| `steering_backends` (M3-05) | a seeded crowd of 100–2,000 agents arriving through a choke point in a wall of circle obstacles; per tick and group, neighbour lists within the separation radius (built outside the timings), then one `MovementBackend` batch with the C# stages and one with the C++ kernels; positions advance with the managed integration (needs the extension) | `managed_nNNNN`, `native_nNNNN` (ms per batch call); the reference workload is 1,000 agents |
| `crowd_2d`, `crowd_3d` (M3-09) | 1,000 units through a choke point and back (`CrowdWorld`): grid paths, the `MovementSystem`, the spatial index, native or C# steering, a grid `FormationLayout` per group order; one tick is one 30 Hz world tick | `--units` (1–10,240; the map stacks one reference lane per 1,024 units), `--steering auto\|managed\|native`, `--variant unbound\|bound` (bound: every unit bound to an `AttributeBridge` with a ×1.0 `movement_speed` modifier, #357); systems are the `MovementSystem` phases (`paths`, `gather`, `neighbors`, `steering`, `integrate`, `clamp`, `apply`, ms per tick); the manifest has every leg (ticks, units finished and failed) and `route_complete`; a deadlocked leg or a failed unit fails the run; see [performance/crowd](performance/crowd/README.md) |
| `simulation_demo_2d`, `simulation_demo_3d` (M4-09) | 5,000 units through a choke point and back (`SimulationDemoWorld`): the `SimulationWorld` with grid paths, a snapshot write per tick, and one MultiMesh update; one tick is one 30 Hz world tick | `--units` (1–6,720, the most the 128-cell map holds); the harness's tick samples are the simulation step plus the snapshot write (no rendering); systems are `sim_step`, `snapshot_copy`, `presentation_update` and the five `stage_*` (usec); the manifest has the legs, the instance count, the buffer bytes, and the node count; see [performance/simulation-demo](performance/simulation-demo/README.md) |
| `flow_field_vs_astar` (M2-07) | same map; per tick one goal and, for N in 1–64, N A* queries against one cold flow-field build plus one batched sample of N positions | `astar_nNNN`, `flow_nNNN` (ms per group); the crossover is the smallest N where flow is cheaper |

The synthetic 2D workload estimates 2D cost; it is not production 2D movement (that is M3) and it
lives only under `benchmarks/`. Both share `ReferenceWorkload`
(`benchmarks/scenarios/common/reference_workload.gd`):

- **Map:** 100 m square, navigation grid of 4 m cells with holes for four box obstacles (a centre
  column with three gaps and one block on the right). 2D scales metres by 32 px.
- **Spawn:** row-major grid over the left area (`SPAWN_AREA`), each point jittered by up to 25 % of a
  cell from a generator seeded with `--seed`. The legacy unit code's `randf()` calls use the global
  generator, which the scenario also seeds.
- **Destinations:** every unit walks to its spawn point mirrored across x = 0 and back, forever
  (`mirror_x_ping_pong`); no input at run time.
- **Camera:** fixed. No HUD, fog, minimap, or selection in the scene; a test enforces an allowlist of
  node classes.
- **Start-up:** units spawn on the first tick after the navigation map serves the map's polygons; the
  warm-up frames absorb the spawn.

Each report carries a `manifest` (`cohors.reference_workload_manifest` v1): scenario, workload kind,
dimension, scene, unit scene, unit count, seed, run index, Godot build, map, spawn, and destination
pattern. The same manifest reproduces the same spawn pattern. Changing the map or patterns invalidates
comparisons with the baseline: bump `MANIFEST_VERSION` and re-baseline.

Note for readers of the 3D numbers: the legacy states print on every state change (`Idle`/`Move`), so
the 3D workload includes that logging cost; the 2D actor does not log.

## Baseline (M0.5-02)

```sh
GODOT=/path/to/Godot_v4.8-stable_mono tools/benchmarks/run-baseline.sh [OUT_DIR]
```

Runs `reference_2d` and `reference_3d` at 100, 500, 1,000, and 2,000 units, **with a 1280×720
window, vsync off, uncapped frame rate**. Each scale gets one warm-up run, which is discarded, and three
measured runs, each in a fresh process. Each run uses at least 5 s or 120 frames of warm-up and at
least 10 s or 300 measured frames. `BaselineReport` (`benchmarks/baseline/`) aggregates them into
`report.json` and `report.md`, using the median of the per-run percentiles.
Default `OUT_DIR` is `docs/performance/baseline/`; per-run reports go to `runs/`.

Before running: close the editor and other load, and **keep the benchmark window visible**. Wayland
and X11 compositors throttle hidden windows to about one presented frame per second. The harness fails
a windowed run when a measured frame takes 900 ms or more, rather than record that stall.

**Attribution.** The legacy simulation runs in engine physics steps, and the engine's time monitors
only report a per-second maximum. The reference scenarios therefore time each step explicitly:

| Series | Measured as | Per |
|---|---|---|
| tick | `physics_frame` signal → next physics step or `process_frame` | physics step |
| `movement` | first → last probe node (`process_physics_priority` min/max): every unit's `_physics_process`, including the state machines | physics step |
| `navigation_and_physics` | last probe → end of step: navigation map sync, path queries, avoidance and its `velocity_computed` callbacks (rotation, `move_and_slide`), physics step | physics step |
| `render_cpu` / `render_gpu` | `RenderingServer` measured viewport render time (+ CPU frame setup) | frame; windowed only |
| `monitors_max_ms.*` | worst per-second value of `TIME_PROCESS`, `TIME_PHYSICS_PROCESS`, `TIME_NAVIGATION_PROCESS` | run |

The dominant system at a scale is the largest p50 cost within one 60 Hz target frame (one step plus
one rendered frame). Runs agree when the spread of their p50 frame and p50 tick is within 10 %.
Vision, selection, animation, and GC are not exercised by the workload; the report states why. Memory
is sampled at the end of measurement: static, RSS and its peak (Linux), video memory, nodes, objects.

Optional scenario methods added for this (additive to C-20): `drain_tick_samples() -> Array` (usec
per engine step; replaces timing `tick()`), Array values in `get_system_timings()`, and
`get_load_ms()`. Summaries also carry `max`. Reports also carry `environment` (CPU, GPU, API, OS,
display, vsync, physics rate), `monitors_max_ms`, and `load_ms`.

## Report — `BenchmarkReport` (C-20), `schema_version` 1

Schema: [`godot/benchmarks/benchmark_report.schema.json`](../godot/benchmarks/benchmark_report.schema.json)
(JSON Schema 2020-12); the runner validates every report it writes with `BenchmarkReport.validate()`,
and a test keeps the two in step.

| Field | Content |
|---|---|
| `schema`, `schema_version` | `"cohors.benchmark_report"`, `1` |
| `status`, `error` | `"ok"` or `"failed"`; the error message when failed |
| `created_utc` | ISO 8601 UTC |
| `engine.version`, `engine.build` | engine version string with `.mono`/`.standard`, engine commit |
| `git_commit` | `$GITHUB_SHA`, else `git rev-parse HEAD`, else `"unknown"` |
| `scenario.id`, `.dimension`, `.unit_count` | from the scenario |
| `seed`, `warmup_frames`, `measured_frames`, `runs` | run parameters |
| `frame_ms`, `tick_ms` | `{p50, p95, p99, samples}` in milliseconds |
| `systems.<name>` | `{p50, p95, p99, samples}` per system the scenario reports |
| `memory.static_bytes`, `.static_peak_bytes` | Godot static memory at the end of the run |
| `notes` | free-form strings |

The schema is additive: new optional fields keep `schema_version`; removing or retyping a field bumps
it. Benchmarks live in `godot/benchmarks/` and are excluded from both export presets.
