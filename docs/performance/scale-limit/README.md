# Scale research: Node movement and SimulationWorld (#574)

**Status: exploratory; this report does not establish a general Cohors unit limit.** It records a paired unit-count sweep on the Windows machine with the same CPU/GPU/RAM model as the approved reference machine, identifies the current scenarios' budget-crossing bands, and defines the next equivalent-workload experiment. It does **not** replace the Linux/Fedora reference-hardware run or declare a product maximum.

## Findings at a glance

- Using 33.3 ms (one 30 Hz tick) as an exploratory ceiling above the frozen 5k budget, the current long-window `crowd_3d` Node scenario is below it at 19k and above it at 20k in three independent runs. `simulation_demo_3d` is below at 18k and above it at 19k. These are **scenario-specific Windows observations**, not comparable architectural limits.
- The two paths do different work: CrowdWorld uses 1,024-unit, 128×72 lanes, 1-unit spacing, a formation order, and budgeted path requests. SimulationDemoWorld uses 6,720-unit, 256×128 lanes, 1.5-unit spacing, one mass order, and `SimulationWorld` plus snapshot/MultiMesh. Equal total counts do not make these workloads equivalent.
- The per-tick coverage probes account for every unit on every sample. In the Node scenario the median effective-moving share is about 69–74%, with the p95 reaching 100%; in the SimulationWorld scenario the median is 99.7–99.8%. Neither route keeps the entire population moving on most samples.
- SimulationWorld's `first_step_ms` is a separate multi-second hitch excluded from tick percentiles: 8.0–9.2 s around 18k–20k, and 10.5 s at 24k in the long-window single-run sweep. This points toward path-request work in #551/#548 as an experiment separate from steady-state steering.
- Near the crossing, Node's largest measured stages are per-unit apply, the fused native steering/neighbour operation, gather and path work. SimulationWorld's `stage_steering` explains almost all tick growth near its crossing.
- The largest p95 in the exploratory data is 57.948 ms at 32,768 Node units; the highest SimulationWorld p95 is 49.715 ms at 60,480 units. Both are from a **short-window, three-repetition capacity probe**, not a long-window route or reference-hardware run. Neither is a Cohors maximum-capacity result.

## Question and decision rule

The research question is: **how do the current Node/MovementSystem and SimulationWorld/MultiMesh demo paths scale under their existing 3D stress workloads, and which measured cost should guide the next experiment?** The count points are matched between paths through 24k, with 6,720 retained as the common point where the previous SimulationDemoWorld cap ended.

The approved budgets are frozen through 5k. For the exploratory counts above that, this report uses 33.3 ms as a visible 30 Hz tick ceiling, not as a newly approved budget. A later capacity statement needs an equivalent workload, three independent runs, the approved Fedora reference machine, a windowed frame/GPU run, state/replay correctness, memory/RSS and allocation/GC data. A single scenario's first budget miss is not a general framework limit.

## Existing Cohors evidence and related issues

| Issue | Evidence or question relevant here |
|---|---|
| [#513](https://github.com/rluders/cohors/issues/513) | The audit separates the Node/MovementSystem path from SimulationWorld. It reports 10k `simulation_tick` p95 35.79 ms on a Windows hardware-equivalent run, with navigation intent and steering both material; earlier measurements also call out allocations/Gen2 and per-stage gaps. |
| [#514](https://github.com/rluders/cohors/issues/514) | Calls for same scale points on both paths, backend/build provenance, sub-stage timing, allocation/GC, density variants, no empty runs and long runs. The current C-20 reports still lack per-step allocation/GC and per-run summaries. |
| [#568](https://github.com/rluders/cohors/issues/568) | Moved the Node path's per-mover tick state into a C# batch workspace. This report measures that code, not the pre-#568 Node implementation. |
| [#548](https://github.com/rluders/cohors/issues/548) | Reachability zones could reject unreachable requests before full path search. Relevant to startup path bursts, not a measured steady-state steering fix. |
| [#551](https://github.com/rluders/cohors/issues/551) | Ready proposal for asynchronous path requests with deterministic delivery, immutable revisions, cancellation and worker-local state. The multi-second SimulationWorld first-step cost supports benchmarking this direction; it does not prove threads will improve end-to-end performance. |
| [#552](https://github.com/rluders/cohors/issues/552) | Hierarchical search targets long grid paths. It is marked needs-design and depends on #548; the present tests do not isolate long-path search cost. |
| [#550](https://github.com/rluders/cohors/issues/550) | Replay checkpoints are not a hot-path optimization. State-hash/replay validation would be useful if worker scheduling or reduction changes are tested. |

Related local evidence: [scale report](../scale/README.md), [SimulationWorld demo report](../simulation-demo/README.md), [Node crowd report](../crowd/README.md), and the [approved reference hardware and procedure](../reference-hardware.md).

## Recoil Engine: concepts reviewed, no code reused

The study is about the problem each technique addresses. Cohors must not copy, translate, adapt or port Recoil code or distinctive expression. The source paths below are pinned to RecoilEngine tree `eedad2aa23c32fe8d8cb6a7864d5e5da6900da6b` for reproducibility.

| Reference | General problem observed | Cohors connection and current decision |
|---|---|---|
| [ThreadPool.h](https://github.com/beyond-all-reason/RecoilEngine/blob/eedad2aa23c32fe8d8cb6a7864d5e5da6900da6b/rts/System/Threading/ThreadPool.h) | Chunked range work and task groups amortize scheduling/atomic-claim overhead; small chunks and waits can erase a gain. | The existing #513 order already postpones parallel steering until the data path and allocations are understood. **Further experiment only:** fixed deterministic ranges after a serial baseline, measuring job overhead, imbalance, p95/p99 and full tick. No scheduler change here. |
| [QTPFS PathThreads.h](https://github.com/beyond-all-reason/RecoilEngine/blob/eedad2aa23c32fe8d8cb6a7864d5e5da6900da6b/rts/Sim/Path/QTPFS/PathThreads.h) and [PathManager.cpp](https://github.com/beyond-all-reason/RecoilEngine/blob/eedad2aa23c32fe8d8cb6a7864d5e5da6900da6b/rts/Sim/Path/QTPFS/PathManager.cpp) | Search/update scratch is worker-local and reserved for repeated work; the manager coordinates asynchronous searches and measures their retained footprint. | Maps to #551's path jobs, revision-valid input, cancellation and fixed-tick delivery. **Separate implementation issue is already open (#551);** the first-step hitch merits testing this path, but this report does not implement it. |
| [SyncUpdatedPathsSystem.cpp](https://github.com/beyond-all-reason/RecoilEngine/blob/eedad2aa23c32fe8d8cb6a7864d5e5da6900da6b/rts/Sim/Path/QTPFS/Systems/SyncUpdatedPathsSystem.cpp) | Completed background work is synchronized/published at a controlled simulation boundary. | Useful design question for #551: define a deterministic visibility/delivery tick rather than exposing completion timing. Cohors must define its own API, ownership and stale-map rule. |
| [PathThreads.h](https://github.com/beyond-all-reason/RecoilEngine/blob/eedad2aa23c32fe8d8cb6a7864d5e5da6900da6b/rts/Sim/Path/QTPFS/PathThreads.h) sparse search data | Sparse/dense scratch structures avoid treating every possible search cell as freshly touched on every query. | Cohors already uses generation-stamped `_seen`/`_closed` arrays in managed `GridPathfinder` and native `Pathfinder::prepare`. **No new pathfinding generation counter is justified**; only profile other dense resets (e.g. vision/query scratch) before proposing a change. |
| [QuadField.h](https://github.com/beyond-all-reason/RecoilEngine/blob/eedad2aa23c32fe8d8cb6a7864d5e5da6900da6b/rts/Sim/Misc/QuadField.h) | Reuses query-result vectors with thread ownership and explicit return to the same owner's cache. | Consistent with #513's persistent scratch-buffer goal and Cohors's existing spatial-index/workspace buffers. **No new pool justified** until per-step allocations, LOH and GC are measured on the actual workloads. |
| [Performance Optimizations discussion #3386](https://github.com/beyond-all-reason/RecoilEngine/discussions/3386) | The author reports a pinned ~32k-unit replay, correctness checks over multiple worker counts and network/render legs, then staged timing comparisons. The thread-pool change reportedly gained only a few percent; simulation/presentation separation had a much larger reported result. Maintainer comments raise soft-real-time deadlines, interpolation/stutter and cache-contention risks. | The reusable idea is the *method*: pinned workloads, correctness before timing, isolated changes, long windows and controlled load. The figures are community reports, not measurements of Cohors and not independently verified here. Cohors already has a SimulationWorld→SnapshotBuffer→MultiMesh path; first measure it windowed before proposing a simulation thread. |

The repository [`LICENSE`](https://github.com/beyond-all-reason/RecoilEngine/blob/eedad2aa23c32fe8d8cb6a7864d5e5da6900da6b/LICENSE) states GPL version 2 or later. This is a clean-room, concepts-only review; no Recoil dependency or source was added.

## Measurement provenance

- **Captured:** 2027-01-02. **Machine:** AMD Ryzen 9 5900X, 12 cores/24 threads; AMD Radeon RX 7900 XTX (driver `32.0.32031.5009`); 64 GiB RAM; Windows Balanced power plan. This matches the CPU/GPU/RAM model in the approved reference hardware, but runs **Windows 11 Pro 10.0.26300**, not Fedora Linux 43; OS, driver and power policy differ. These are hardware-matched Windows measurements, not the approved reference-machine verdict.
- **Engine/runtime:** Godot 4.8-stable .NET, build `6b1d9928daae3867beddb1110a99468b4b09cf34`; .NET SDK 10.0.405 / runtime 10.0.16. C# built with `dotnet build godot/Cohors.csproj -p:Optimize=true --no-incremental`; `dotnet msbuild ... -getProperty:Optimize -p:Optimize=true` returned `true` (Debug configuration with compiler optimizations enabled, not Release).
- **Native backend:** the benchmark manifests report `native` for SimulationWorld kernels and both `native` steering and `native` neighbour index for `crowd_3d`. The Godot editor selects the local `libcohors_native.windows.template_debug.x86_64.dll` (SHA-256 `DB70864E78405711B342F0FB12EE9C2C2ECFA088791BF0687301FAF02C62F0B2`); the report asserts the backend actually used. The DLL is git-ignored, and its build provenance/source-tree hash is not included in C-20.
- **Mode:** headless, so no draw/GPU upload or windowed frame verdict. Fixed 30 Hz simulation workloads, seed 1. Performance runs were 30 warm-up frames followed by 2,800 measured frames for `crowd_3d`, 1,500 for `simulation_demo_3d`; C# `Optimize=true`, native backend, 3D.
- **Counts:** 6,720; 10,000; 16,000; 17,500; 18,000; 19,000; 20,000; 24,000, matched between the two scenarios. At 16k, 18k, 19k and 20k, three separate Godot processes were run with `--runs 1` to preserve independent per-run percentiles. A separate `--runs 3` invocation is retained as the harness's pooled-sample confirmation (one process, three world setups).
- **Source revision:** the raw C-20 reports record `git_commit=2e8c86c`. The long-window/boundary reports were run with a diagnostic-only addition to `CrowdScenario._describe_world()` that counts final mover states at teardown, after the timed interval; the movement/demo tick logic is unchanged. The earlier `early-window-sweep` predates that manifest field. Per-sample state coverage is a separate post-timing probe. No movement optimization was made during the measurements.
- **Evidence:** individual C-20 `report.json`/stdout logs, pooled confirmation reports, and per-tick coverage reports are under [`runs/windows-5900x-optimized/`](runs/windows-5900x-optimized/). Exact PowerShell loops are under its `commands/` directory. The per-tick probe is [`godot/benchmarks/scale_limit_coverage.gd`](../../../godot/benchmarks/scale_limit_coverage.gd).

### Exact benchmark commands

From repository root, after building the native extension and importing the pinned Godot project (Windows command used here):

```powershell
$Godot = 'C:\Program Files (x86)\Godot\Godot_v4.8-stable_mono_win64_console.exe'

# Optimized C# in the Debug configuration; verify the property is true.
dotnet build godot/Cohors.csproj -p:Optimize=true --no-incremental
dotnet msbuild godot/Cohors.csproj -getProperty:Optimize -p:Optimize=true

# Node path: repeat with --units N. Native steering and native spatial index are asserted in each manifest.
& $Godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- `
  --scenario crowd_3d --units 19000 --steering native --seed 1 `
  --warmup 30 --frames 2800 --runs 1

# SimulationWorld + MultiMesh path. The manifest must say kernels=native.
& $Godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- `
  --scenario simulation_demo_3d --units 18000 --seed 1 `
  --warmup 30 --frames 1500 --runs 1

# Companion population-state samples; separate run so state scans do not enter tick timings.
& $Godot --headless --path godot --script res://benchmarks/scale_limit_coverage.gd -- `
  --scenario crowd_3d --units 19000 --steering native --seed 1 `
  --warmup 30 --frames 2800 --build optimized-debug `
  --out user://benchmarks/scale_limit_coverage/crowd_3d_19000.json
```

The independent run 2/3 commands are identical except `--run-index 2`/`3` and `--runs 1`. The short-window capacity sweep used 30 warm-up frames, 300 measured frames and `--runs 3`; its reports are separated under `early-window-sweep` because they do not cover the same route phase as the long-window table.

## Long-window route stress sweep

Tick timing in ms; one independent process per row here (`n=2,800` crowd samples; `n=1,500` SimulationWorld samples). These single-run rows locate the curve; the 16k–20k boundary is repeated separately below.

| Units | Node `crowd_3d` p50 / p95 / p99 | SimulationWorld `simulation_demo_3d` p50 / p95 / p99 |
|---:|---:|---:|
| 6,720 | 6.881 / 12.117 / 14.909 | 9.898 / 12.362 / 13.414 |
| 10,000 | 12.181 / 18.088 / 21.347 | 11.975 / 16.448 / 17.677 |
| 16,000 | 21.078 / 27.026 / 30.764 | 20.261 / 28.330 / 30.333 |
| 17,500 | 23.121 / 28.310 / 32.098 | 23.783 / 31.345 / 33.517 |
| 18,000 | 23.832 / 31.256 / 34.804 | 26.117 / 31.149 / 32.479 |
| 19,000 | 26.061 / 32.402 / 36.647 | 27.587 / 35.692 / 38.028 |
| 20,000 | 27.474 / 34.667 / 39.148 | 32.385 / 37.862 / 40.084 |
| 24,000 | 31.939 / 39.717 / 44.626 | 35.978 / 42.978 / 45.168 |

These are long windows through the stressful route phase, not a guarantee that every full route completed. At the end, CrowdWorld had completed two legs at 6,720/10k and one leg at 16k–24k; the current return leg had 15,951/16k, 17,403/18k, 18,260/19k, 19,044/20k and 21,337/24k finished. SimulationDemoWorld was still in its first leg at tick 1,530, with 1,781/6,720 through 7,892/24k within arrival distance. All C-20 runs returned `status=ok`, empty manifest errors and zero failed units in completed/current crowd legs; SimulationDemoWorld reports `moved_units=1.0` with no manifest error. In the crowd manifest `route_complete` summarizes recorded legs; inspect `current_leg` for the route still in progress at the end of sampling. Raw `current_leg`/`legs` fields are in each report manifest. This validates scenario execution, not cross-tier state/replay equivalence: the workloads are different.

A 33.3 ms p95 line is crossed between 19k–20k by the Node run and 18k–19k by SimulationWorld in this sweep. Three independent-process runs at the boundary are below. This is a result for these two workloads on this Windows environment, **not a Cohors-wide maximum**.

### Independent run results at the boundary

Every row is one Godot process, one seed, one full measurement window. Values are p50 / p95 / p99 / max in ms; n=2,800 for Node and n=1,500 for SimulationWorld.

| Scenario | Units | Run | p50 | p95 | p99 | Max |
|---|---:|---:|---:|---:|---:|---:|
| Node | 16,000 | 1 | 21.078 | 27.026 | 30.764 | 165.065 |
| Node | 16,000 | 2 | 21.115 | 28.506 | 32.040 | 133.151 |
| Node | 16,000 | 3 | 21.994 | 28.730 | 32.147 | 143.399 |
| Node | 18,000 | 1 | 23.832 | 31.256 | 34.804 | 163.927 |
| Node | 18,000 | 2 | 24.756 | 30.820 | 35.132 | 192.019 |
| Node | 18,000 | 3 | 24.610 | 30.409 | 34.357 | 165.730 |
| Node | 19,000 | 1 | 26.061 | 32.402 | 36.647 | 168.490 |
| Node | 19,000 | 2 | 26.767 | 32.916 | 35.820 | 193.909 |
| Node | 19,000 | 3 | 25.376 | 32.193 | 35.326 | 163.707 |
| Node | 20,000 | 1 | 27.474 | 34.667 | 39.148 | 175.061 |
| Node | 20,000 | 2 | 28.061 | 33.803 | 37.501 | 169.849 |
| Node | 20,000 | 3 | 26.726 | 34.029 | 37.507 | 172.862 |
| SimulationWorld | 16,000 | 1 | 20.261 | 28.330 | 30.333 | 34.695 |
| SimulationWorld | 16,000 | 2 | 20.540 | 26.612 | 28.043 | 31.592 |
| SimulationWorld | 16,000 | 3 | 20.340 | 28.586 | 30.783 | 32.151 |
| SimulationWorld | 18,000 | 1 | 26.117 | 31.149 | 32.479 | 35.922 |
| SimulationWorld | 18,000 | 2 | 26.159 | 31.385 | 33.011 | 35.502 |
| SimulationWorld | 18,000 | 3 | 24.978 | 32.850 | 34.838 | 37.454 |
| SimulationWorld | 19,000 | 1 | 27.587 | 35.692 | 38.028 | 40.014 |
| SimulationWorld | 19,000 | 2 | 28.391 | 34.357 | 36.030 | 43.112 |
| SimulationWorld | 19,000 | 3 | 27.458 | 35.059 | 37.338 | 39.142 |
| SimulationWorld | 20,000 | 1 | 32.385 | 37.862 | 40.084 | 42.462 |
| SimulationWorld | 20,000 | 2 | 30.329 | 39.179 | 41.320 | 46.411 |
| SimulationWorld | 20,000 | 3 | 30.608 | 37.943 | 40.198 | 42.869 |

Run-level percentile mean ± sample standard deviation (`s`, n=3); `largest run p95` is the greatest individual p95 observed at that point:

| Scenario | Units | p50 mean ± s | p95 mean ± s | p99 mean ± s | Variance p50/p95/p99 (ms²) | Largest run p95 |
|---|---:|---:|---:|---:|---:|---:|
| Node | 16,000 | 21.396 ± 0.519 | 28.087 ± 0.926 | 31.650 ± 0.769 | 0.269 / 0.857 / 0.591 | 28.730 |
| Node | 18,000 | 24.399 ± 0.497 | 30.828 ± 0.424 | 34.764 ± 0.389 | 0.247 / 0.180 / 0.151 | 31.256 |
| Node | 19,000 | 26.068 ± 0.696 | 32.504 ± 0.372 | 35.931 ± 0.667 | 0.484 / 0.138 / 0.445 | 32.916 |
| Node | 20,000 | 27.420 ± 0.669 | 34.166 ± 0.448 | 38.052 ± 0.949 | 0.448 / 0.201 / 0.901 | 34.667 |
| SimulationWorld | 16,000 | 20.380 ± 0.144 | 27.843 ± 1.073 | 29.720 ± 1.469 | 0.021 / 1.151 / 2.158 | 28.586 |
| SimulationWorld | 18,000 | 25.751 ± 0.670 | 31.795 ± 0.922 | 33.443 ± 1.237 | 0.449 / 0.850 / 1.530 | 32.850 |
| SimulationWorld | 19,000 | 27.812 ± 0.506 | 35.036 ± 0.668 | 37.132 ± 1.015 | 0.256 / 0.446 / 1.030 | 35.692 |
| SimulationWorld | 20,000 | 31.107 ± 1.115 | 38.328 ± 0.738 | 40.534 ± 0.683 | 1.243 / 0.545 / 0.466 | 39.179 |

Here `s` is the sample standard deviation across the three independent process-level percentiles; the variance column is `s²` in the order p50/p95/p99. This is run-to-run dispersion (`n=3`), not a confidence interval or within-run sample variance. The largest p95 in this replicated boundary set is 39.179 ms (SimulationWorld, 20k, run 2). Across the wider long-window single-run sweep it is 42.978 ms at 24k SimulationWorld. In the **separate short-window capacity probe**, the largest p95 across either path is 57.948 ms at 32,768 Node units; the highest SimulationWorld p95 there is 49.715 ms at 60,480 units. That series has only 300 frames × 3 repetitions and an early route window. These are three different scopes, not one common maximum statistic.

The benchmark runner's pooled `--runs 3` reports are also preserved for the four boundary points. They summarize all samples from three scenario instances in one process; this is not the same statistic as the run-level mean/variance above. One result is particularly close: pooled Node 20k p95 is 33.188 ms (0.112 ms under 33.3), while the three independent process p95s are all above it (33.803–34.667 ms). Treat the Node crossing as unresolved at sub-millisecond precision and repeat on the approved reference OS.

| Scenario | Units | Pooled p50 | Pooled p95 | Pooled p99 | Pooled max | Samples |
|---|---:|---:|---:|---:|---:|---:|
| Node | 19,000 | 25.400 | 31.809 | 35.612 | 159.506 | 8,400 |
| Node | 20,000 | 26.990 | 33.188 | 37.157 | 176.260 | 8,400 |
| SimulationWorld | 18,000 | 24.936 | 31.419 | 33.295 | 36.975 | 4,500 |
| SimulationWorld | 19,000 | 27.963 | 35.017 | 37.544 | 40.924 | 4,500 |

### Per-stage profile near the boundary

Per-stage p95 in ms. Each cell is the mean ± sample SD of the three independent process-level p95 values. Do not sum per-stage p95 values: their percentile samples do not necessarily occur on the same ticks.

**Node / MovementSystem (`crowd_3d`, native steering + native index)**

| Units | Paths | Gather | Neighbours | Steering | Integrate | Clamp | Apply |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 16,000 | 6.22 ± 0.27 | 4.37 ± 0.20 | 0.00 ± 0.00* | 8.92 ± 0.51 | 0.41 ± 0.00 | 0.52 ± 0.02 | 13.41 ± 1.11 |
| 18,000 | 6.39 ± 0.22 | 4.81 ± 0.04 | 0.00 ± 0.00* | 10.11 ± 0.29 | 0.45 ± 0.01 | 0.59 ± 0.01 | 14.55 ± 0.66 |
| 19,000 | 6.48 ± 0.17 | 5.10 ± 0.19 | 0.00 ± 0.00* | 10.78 ± 0.22 | 0.48 ± 0.01 | 0.61 ± 0.01 | 15.29 ± 0.46 |
| 20,000 | 6.42 ± 0.02 | 5.23 ± 0.14 | 0.00 ± 0.00* | 11.43 ± 0.22 | 0.50 ± 0.00 | 0.64 ± 0.01 | 15.88 ± 0.54 |

\* `neighbors=0` does **not** mean neighbour work is free: this native path collects neighbours and computes steering through a fused call; the current report does not split those costs.

**SimulationWorld + MultiMesh (`simulation_demo_3d`, native kernels)**

| Units | Navigation intent | Steering | Movement | Post-step | sim_step | Snapshot copy | Presentation update |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 16,000 | 0.03 ± 0.00 | 25.82 ± 0.95 | 1.00 ± 0.01 | 0.77 ± 0.03 | 27.27 ± 1.05 | 0.66 ± 0.00 | 0.73 ± 0.01 |
| 18,000 | 0.04 ± 0.01 | 29.74 ± 0.86 | 1.14 ± 0.02 | 0.89 ± 0.05 | 31.23 ± 0.90 | 0.75 ± 0.02 | 1.03 ± 0.02 |
| 19,000 | 0.04 ± 0.00 | 32.73 ± 0.45 | 1.22 ± 0.03 | 0.95 ± 0.03 | 34.41 ± 0.63 | 0.79 ± 0.01 | 1.04 ± 0.02 |
| 20,000 | 0.05 ± 0.00 | 35.88 ± 0.62 | 1.30 ± 0.03 | 1.02 ± 0.04 | 37.69 ± 0.70 | 0.85 ± 0.02 | 1.08 ± 0.04 |

`stage_steering` includes spatial query and native steering; its internal split is not reported in this C-20 data. Stack sampling (`dotnet-trace`/WPA) was unavailable in this environment, so this is the harness's coarse phase profile, not a sampled call-stack profile.

The Node increase from 19k to 20k is led by `apply` (+0.59 ms in the three-run mean p95), then fused `steering` (+0.65) and `gather` (+0.13); the measured `paths` phase is approximately flat. For SimulationWorld, `stage_steering` rises 29.74→32.73 ms from 18k to 19k, while navigation intent, movement and snapshot remain about 0.04, 1.2 and 0.8 ms. This explains the crossing in these scenarios. The earlier `simulation_tick` benchmark has a different order schedule and found navigation intent material at 10k; do not generalize this demo's 0.04 ms path stage to other SimulationWorld workloads.

## Population-state coverage during the measured windows

The companion probe samples every measured tick in a separate, deterministic run using the same scenario, seed, warm-up and frame count. It runs **after** the latency capture and does not feed its per-unit state scan into tick timings. In Node, the probe records `idle`, `pending_path`, order-state `MOVING`, and effective nonzero velocity (`speed > 0.01`). In SimulationWorld it counts snapshot velocities above the same threshold and the stationary remainder. All sample rows account for exactly the requested unit count; `population_mismatch_ticks=0` for every report.

| Scenario / units | Samples | Median effective-moving share | p95 moving share | All units moving | ≥90% moving, no Node path pending |
|---|---:|---:|---:|---:|---:|
| Node 16k | 2,800 | 73.6% | 100.0% | 39 ticks | 932 ticks |
| Node 18k | 2,800 | 74.2% | 100.0% | 22 ticks | 896 ticks |
| Node 19k | 2,800 | 74.3% | 100.0% | 17 ticks | 877 ticks |
| Node 20k | 2,800 | 73.9% | 100.0% | 9 ticks | 862 ticks |
| SimulationWorld 16k | 1,500 | 99.8% | 100.0% | 192 ticks | n/a; no asynchronous path-pending state |
| SimulationWorld 18k | 1,500 | 99.8% | 100.0% | 188 ticks | n/a |
| SimulationWorld 19k | 1,500 | 99.8% | 100.0% | 185 ticks | n/a |
| SimulationWorld 20k | 1,500 | 99.7% | 100.0% | 180 ticks | n/a |

This confirms every unit is represented in every sample, but it also shows a coverage difference: the SimulationDemo workload has almost all units moving at the median tick; the Node crowd workload has only about three quarters moving at the median, with full-population motion concentrated in a short choke interval. The Node result is a full-world processing benchmark, not 2,800 ticks of 100%-active movement. That is another reason the two paths cannot be ranked as if they ran identical work.

## Startup, memory and high-count exploratory window

SimulationDemo's `first_step_ms` is excluded from its tick percentile because it occurs during warm-up; it is still a real user-visible hitch. Single-run values were 3.12 s (6,720), 3.72 s (10k), 6.27 s (16k), 7.35 s (17.5k), 7.94 s (18k), 8.57 s (19k), 9.23 s (20k), and 10.53 s (24k). The reports show one initial mass path request per unit. This is not a steady tick; it is a distinct path-request/startup issue.

The C-20 reports expose Godot static memory and peak, object and node counts. They do **not** record Windows RSS/working-set high-water, managed bytes per step, or Gen0/1/2 deltas. Do not interpret `static_peak_bytes` as process RSS or claim that the GC budget passed.

The early-window sweep (30 warm-up, 300 measured frames, `--runs 3`, 900 pooled samples per point) extends the current demo limits to 32,768 Node units and 60,480 SimulationWorld units. It is preserved separately and is not used for the long-window threshold above. The table shows p50 / p95 / p99 in ms:

| Units | Node `crowd_3d` | SimulationWorld `simulation_demo_3d` |
|---:|---:|---:|
| 6,720 | 8.259 / 13.338 / 15.615 | 3.461 / 7.494 / 11.352 |
| 10,000 | 14.547 / 18.728 / 21.693 | 4.717 / 7.133 / 14.233 |
| 16,000 | 23.126 / 27.814 / 29.905 | 7.755 / 11.391 / 12.227 |
| 18,000 | 32.048 / 38.033 / 41.751 | — |
| 19,000 | 32.663 / 39.042 / 43.121 | — |
| 20,000 | 28.399 / 33.784 / 38.546 | 10.395 / 15.760 / 17.012 |
| 24,000 | 31.778 / 38.104 / 41.176 | 13.005 / 20.262 / 21.946 |
| 32,768 | 48.895 / 57.948 / 61.237 | 18.981 / 29.924 / 32.499 |
| 40,000 | — | 24.271 / 35.436 / 37.583 |
| 48,000 | — | 27.599 / 39.246 / 41.975 |
| 60,480 | — | 33.289 / 49.715 / 53.666 |

Its largest p95 is 57.948 ms at 32,768 Node units; the highest SimulationWorld p95 is 49.715 ms at 60,480 units. The last-run manifest records `first_step_ms` 29.80 s there; C-20 does not summarize first-step time across the three repetitions. These are useful scale-stress points, but the short window misses later route phases and is not an approved-platform capacity verdict. The non-monotonic 18k–20k Node p50s also underline that this pooled early window is not the basis for the threshold; see the independent long-window runs.

## Comparison: what is and is not equivalent

**The common factor is unit count; the workload is not common.** At the same total count:

- `crowd_3d` uses 128×72 cells per lane, 1,024-unit lane capacity, 1-unit spacing, an 8-cell choke gap, per-lane formation orders and a budget that spreads path replies over ticks. Counts above 1,024 add lane replicas. `MovementSystem` handles individual Node-backed `UnitMover`s.
- `simulation_demo_3d` uses 256×128 cells per lane, 6,720-unit lane capacity, 1.5-unit spacing, a 17-cell choke gap, one mass order and `SimulationWorld` plus snapshot/MultiMesh. The mass order is submitted at leg start; initial path work is front-loaded into the first step and may be bounded by the world's path budget.

Density, map dimensions, lane replication, formation, path delivery and active-state coverage all differ. This side-by-side answers “how does each existing demo scale when configured for N units?” It does **not** answer “which architecture handles the same workload faster?”

## What the measurements suggest (hypotheses, not optimizations)

1. **Node path, per-unit presentation/apply work remains the largest measured stage** after #568 batching; `gather` and the fused native spatial/steering operation are next. A follow-up experiment should separate transforms/presentation from simulation and record the cost of active vs idle movers.
2. **SimulationWorld's steady-state demo tick growth near these counts is driven by steering/neighbour work**, while its first mass order has a much larger one-off path-search cost. Benchmark #513's `simulation_tick` results have a different order pattern and show navigation intent too; the cost attribution is workload-specific.
3. **The first-order hitch makes #551 / #548 a complementary path to >10k**, but a worker experiment needs immutable map revision, bounded queues, deterministic delivery tick, cancellation, stale-result rules and a wait counter. Do not add threads before the serial baseline and allocations are measured.
4. **Chunked parallel steering is a later experiment**, not this PR. Start from the serial baseline; test fixed chunk sizes and 1/2/4/6/8/12 workers, including scheduler/barrier cost, load imbalance at the choke, p95/p99, CPU usage and deterministic state hashes. The Recoil discussion's own thread-pool result was modest and maintainers discuss soft-real-time/cache risks.
5. **Scratch buffers/CSR/generation counters overlap with #513/#514**, and spatial scratch is already reused in parts of Cohors. First add trustworthy per-step allocation, GC, retained-memory and stage counters; then test one representation against the same uniform, clustered and choke workloads.
6. **Presentation decoupling already exists** in SimulationWorld→SnapshotBuffer→MultiMesh. It has not been evaluated here with a window/GPU; use the reference-machine 1280×720 method before proposing a simulation thread.

## Limitations

- Same 5900X/RX 7900 XTX/RAM model, but Windows 11/AMD driver instead of the approved Fedora/Mesa setup; no absolute verdict against reference budgets.
- Headless only. Frame p95 excludes draw/GPU work.
- No managed allocation, Gen0/1/2, RSS, CPU-utilization or GPU-utilization measurements in the C-20 report. C-20 stores percentile summaries and sample counts, not per-tick latency samples; the variance above is across independent run-level percentiles, not within-run samples.
- The native kernels are asserted by the actual backend fields in each manifest, but the local git-ignored DLL's build/source hash is not captured.
- Stage timers locate major costs but do not split native neighbour collection, marshalling and kernel work, and are not a sampled call-stack profile.
- Independent run variance is modest for p95 here, but run max has large outliers (up to 193.9 ms Node; 46.4 ms SimulationWorld). `p95` does not hide the need for long-run GC and max-tail measurements.
- The report's one-run sweep and short-window high-count data are exploratory; the three-run boundary series is still on the Windows platform, not Fedora reference.

## Second battery: equivalent workloads for architectural comparison

**Overall decision: Further experiment.** Before comparing architectures or publishing an Xk limit, create one benchmark workload consumed by both execution paths rather than comparing the existing demos.

1. Define one versioned workload description: same map cells/cell size, obstacle geometry and choke, spawn coordinates/jitter, team split, formation/target destinations, MovementProfile, tick rate, seed and order schedule. Both implementations consume this definition; only the movement execution path differs.
2. Use a fixed base lane matching the existing 6,720-unit pattern (256×128 cells, 80 columns, 1.5 spacing, 17-cell gap) and replicate identical lanes above 6,720. Add identical sample counts to both paths: 100, 500, 1k, 2k, 5k, 6,720, 10k, 12k, 14k, 16k, 17.5k, 18k, 19k, 20k, 24k, then 32k where both implementations can build it.
3. Include separate uniform, clustered, choke-point and many-destination variants from #513. Specify whether all paths must be resolved before steady-state sampling; report cold first-order latency separately from warm tick time.
4. Run at least three independent processes per point with C# configuration and backend asserted. Save each report/manifest/log, then compute mean and standard deviation of p50/p95/p99 across runs; retain the maximum observed p95 and max tick. Add the C-20 fields still missing: per-step allocated bytes and Gen0/1/2, RSS/working-set high-water, native substage timing and run provenance.
5. Sample state/coverage each tick: total represented, path pending, order active, nonzero velocity, completed/failed. Assert the accounting sums to N. Keep diagnostic state scans outside tick timing or quantify their overhead.
6. After headless runs, repeat the same seeds and counts windowed at 1280×720 on the Fedora reference hardware, VSync off, visible window; report frame and tick separately, plus GPU/CPU utilization where available. Keep a 10–30 minute GC/retention run separate from short percentile runs.
7. Correctness gate before any architecture change: compare state hashes/trajectory at fixed tick checkpoints and route outcomes. Only then test one hypothesis at a time: reusable buffers/CSR, path query changes (#548/#551/#552), then fixed deterministic chunks. Keep the single-threaded baseline for rollback.

This battery can establish a **workload-specific, hardware-specific operational threshold**. It should not be phrased as “Cohors supports at most X units” until density variants, 2D/3D, windowed rendering, memory/GC and correctness are covered.
