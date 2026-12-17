# 10 — Performance Budgets and Metrics

Acceptable performance is defined here, not inferred. The budgets below were approved in M0.5-03 (2026-12-14) against the [M0.5 baseline](../../performance/baseline/README.md) on the [reference hardware](../../performance/reference-hardware.md); changes require owner approval. ADR-026 governs promotion and demotion between language tiers.

## Reference workload

- Target reference unit: move, separation, simple targeting, no skeletal animation. M0.5 records
  separate legacy 3D and synthetic 2D workloads and reports which systems each exercises.
  The workloads are `reference_3d` and `reference_2d` (M0.5-01); map, spawn, and destination
  patterns are defined in `benchmarks/scenarios/common/reference_workload.gd` and described in
  [docs/benchmarks.md](../../benchmarks.md#reference-workloads-m05-01).
- Baseline (M0.5-02): [docs/performance/baseline/](../../performance/baseline/README.md).
- Scales: 100, 500, 1,000, 2,000, 5,000, and 10,000 units.
- Engine build: Godot 4.8-stable .NET, official build `6b1d9928d`. Reference hardware, OS, driver,
  power profile, and the exact measurement commands: [reference-hardware.md](../../performance/reference-hardware.md).
- Targets: desktop (Windows, Linux, macOS) and consoles. No browser or mobile.

## Metrics to record

Reports use the `BenchmarkReport` schema (C-20, `schema_version` 1): see `docs/benchmarks.md` and
`godot/benchmarks/benchmark_report.schema.json`. M0.5 adds fields additively.

- Frame time and FPS: p50, p95, p99.
- Simulation tick time: p50, p95, p99.
- Per-system split: navigation, movement, vision, combat, selection, physics, animation, rendering, managed allocations/GC, memory.
- CPU and GPU memory high-water marks.
- Load time and steady-state memory.
- Simulation and rendering are always reported separately.

## Approved budgets (M0.5-03)

Approved on 2026-12-14 for the desktop reference workloads on the reference hardware. Budgets apply
per milestone to the framework's reference scenes; they are not a promise about every game.

| Scale | Frame p95 | Simulation tick p95 | Memory high-water | Notes |
|---|---|---|---|---|
| 1k | 16.6 ms (60 FPS) | 8 ms | 512 MB | comfortable target |
| 2k | 16.6 ms (60 FPS) | 16.6 ms | 1 GB | first vertical slice |
| 5k | 33.3 ms (30 FPS) | 33.3 ms | 2 GB | scale target |
| 10k | 50 ms (20 FPS) | 33.3 ms | 2 GB | experimental; report only |

- **Ratios:** for both frame and tick times, p95 must be at most 1.5× p50 and p99 at most 2× p50.
  The frame ratio applies to the fixed-tick pipeline (M4). Until then, frames are uncapped and
  decoupled from physics steps, so frame p50 mostly shows render-only frames; see the baseline
  interpretation.
- The target simulation runs at a fixed 30 Hz, so the tick interval is 33.3 ms. The baseline
  measures the current frame-driven addon, which steps physics at 60 Hz, in 3D, plus a
  benchmark-only 2D equivalent. The fixed tick arrives in M4-01.
- Frame budgets are for the reference scene, not an empty scene.
- No Gen2 GC collections during a steady-state benchmark run, and Gen0 collections must not dominate
  the p95 spike. This applies from the first C# tier; the baseline has no managed heap.
- Console budgets are set per platform during console validation (M7-05) and should meet or beat
  the desktop 5k target where the hardware allows. M0.5 measures desktop only.
- The provisional values were approved unchanged. They target the new architecture, not the
  prototype, so the baseline misses are recorded below and are not hidden by lowering the budgets.

### Baseline against the budgets

The worse of 2D and 3D, from the [M0.5 baseline](../../performance/baseline/README.md). Margin is
budget − measured; a negative margin is a miss. Memory budgets are read as MiB/GiB.

| Scale | Metric | Budget | 2D baseline | 3D baseline | Margin (worse) | Owner of the fix |
|---|---|---|---|---|---|---|
| 1k | frame p95 | 16.6 ms | 7.21 ms | 9.54 ms | +7.1 ms | — |
| 1k | tick p95 | 8 ms | 8.18 ms | 10.54 ms | **−2.5 ms** | M3-05 (native avoidance), M4-01 (fixed tick) |
| 1k | memory high-water (RSS peak) | 512 MB | 305 MiB | 360 MiB | +152 MiB | — |
| 1k | tick p95 / p50 | ≤ 1.5 | 1.28 | 1.20 | pass | — |
| 2k | frame p95 | 16.6 ms | 148.04 ms | 355.73 ms | **−339 ms** | M4-01 (fixed tick ends the physics catch-up spiral), M3-05, M2-09/M2-10 |
| 2k | tick p95 | 16.6 ms | 20.76 ms | 44.01 ms | **−27.4 ms** | M3-05 (steering/avoidance kernels), M2-09/M2-10 (C++ navigation) |
| 2k | memory high-water (RSS peak) | 1 GB | 337 MiB | 427 MiB | +597 MiB | — |
| 2k | tick p95 / p50, p99 / p50 | ≤ 1.5, ≤ 2 | 1.32, 1.40 | 1.49, 1.60 | pass | — |
| any | frame p95 / p50 | ≤ 1.5 | 1.5–9.3 | 1.4–13.6 | **miss** | M4-01 (fixed tick with interpolated rendering) |
| 5k, 10k | all | — | not measured | not measured | — | M4-09 measured 5k (below); 5k and 10k in the [scale report](../../performance/scale/README.md) (M7-05) |

Navigation and physics take 85–89 % of the baseline tick (budget share: 45 % for the combined legacy
series, below), so the tick misses are attributed to navigation and avoidance. Movement scripts stay
within their 20 % share at every scale (10–16 %).

### Simulation tick against the budgets (M4-08)

The first measurement of the full M4 tick is in [tick-tier](../../performance/tick-tier/README.md) (shared build VM, headless, Debug; not the reference hardware). Tick p95 is 120.4 / 291.1 / 1,287.0 ms at 1k / 2k / 5k against 8 / 16.6 / 33.3 ms: a miss at every scale, attributed to steering neighbour search and navigation intent (both required C++ kernels not yet wired into the world). Storage, commands, integration, and snapshots pass their shares. See ADR-028.

### 5,000-unit demo against the budgets (M4-09)

The 5,000-unit demo ([simulation-demo](../../performance/simulation-demo/README.md), shared build VM,
headless, Debug C#, native kernels; not the reference hardware) measures tick p95 30.5 ms (2D) and 30.0 ms (3D)
against 33.3 ms, p95/p50 1.29 and p99/p50 1.32, and an RSS peak of 228 MiB against 2 GB. These are two measured runs, not the three this page asks for, so they are preliminary. The frame budget has no
verdict until a windowed run on the reference hardware. The steering stage is over its share (26 ms against
6.7 ms), recorded with its next action in that report.

### 5k and 10k against the budgets (M7-05)

[Scale report](../../performance/scale/README.md): shared build VM, headless, not the reference hardware, so no frame verdict. With the C++ kernels wired, simulation tick p95 is 32.2 ms at 5k (budget 33.3 ms: pass, but navigation intent and steering/movement exceed their shares) and 76.0 ms at 10k (budget 33.3 ms: miss, report only). Presentation CPU cost is 0.7–1.3 ms p95 at 5k/10k in 2D and 3D. The budgets are unchanged: the measurement does not require revising them, and the VM result is not a reference-hardware verdict. Console budgets stay unset: the console decision is *deferred* (ADR-022).

## Per-system budgets and attribution

The aggregate table is the pass/fail gate. Each benchmark report also records a p95 for every stage
below; a stage's per-system budget is its frozen share of the same aggregate p95.

| Stage | Share of tick p95 | Share of frame p95 |
|---|---|---|
| navigation queries, pathfinding, and flow fields | 35% | — |
| movement, steering, and separation | 20% | — |
| vision update | 20% | — |
| commands, selection, and queues | 5% | — |
| snapshot copy and bookkeeping | 10% | — |
| other tick work | 10% | — |
| presentation update | — | 15% |
| physics, animation, and other frame work | — | 25% |
| render submission and GPU | — | 60% |

- A stage is over budget when its measured p95 exceeds its frozen share of the aggregate p95 at the
  same scale, even if the aggregate passes.
- An aggregate miss is attributed to every stage that exceeds its share. If no stage does, the report
  must record the miss as unattributed and propose a budget revision; it must not hide the miss in an
  average.
- Memory is attributed by owner category: simulation storage, snapshot buffers, presentation,
  navigation/vision grids, and engine/resources. M0.5-03 records an allowance per category; an owner
  over its allowance is a per-system miss even if aggregate memory is within budget.
- **Frozen in M0.5-03 (2026-12-14).** Changing a share or an allowance requires an ADR-026
  amendment and a new benchmark.
- **Legacy series:** until the tick pipeline (M4) separates them, the baseline's combined
  `navigation_and_physics` series is compared against navigation + other tick work (**45 %**),
  `movement` against movement (**20 %**), and `render_cpu` + `render_gpu` against render submission and
  GPU (**60 %** of frame p95).
- **Memory allowances** (share of the memory high-water budget at the same scale):

  | Owner | Allowance |
  |---|---|
  | simulation storage | 25 % |
  | snapshot buffers | 10 % |
  | presentation | 25 % |
  | navigation/vision grids | 15 % |
  | engine/resources | 25 % |

## Known heavy systems (C++ regardless of the baseline)

ADR-026 makes these required C++ kernels whatever the baseline shows: grid/navigation queries, A* and
Dijkstra, flow fields, the spatial hash, steering/avoidance with batch movement integration, and grid
vision. The baseline agrees: navigation and avoidance dominate the tick at every measured scale.

## Benchmark method

- Fixed camera, fixed seed, fixed unit workload, warm-up run, then three measured runs.
- Report median, p95, and p99, plus the hardware and engine build.
- Publish the report with the milestone. Later milestones compare against the same scene and workload.
- Do not mix rendering cost with simulation cost.

## Tier promotion and demotion

- The table sets aggregate limits and M0.5-03 freezes these limits and the attribution rule for the
  desktop reference workloads.
- A known heavy system in ADR-026 is a required C++ target; benchmark its port against the interim.
- For systems outside the required C++ list, promote only when profiling attributes a measured
  aggregate budget miss to that system.
- A cheaper tier may replace a more expensive one for those systems when all applicable aggregate
  budgets still pass, even if C# or GDScript runs slower.
- Attribute a miss to a system only when repeated runs at the same scale, hardware, seed, and inputs
  show a cost delta beyond run-to-run variation. Record aggregate and per-system deltas; never add
  isolated percentiles together.
- Every migration needs an equivalence test and a before/after benchmark.
