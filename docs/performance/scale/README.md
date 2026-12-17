# 5k and 10k units report, and the console decision (M7-05)

What the framework does at 5,000 and 10,000 units, measured, and what console support means today.
Budgets: [plan/10](../../planning/plan/10-performance-budgets.md). Earlier evidence:
[M0.5 baseline](../baseline/README.md), [tick tier (M4-08)](../tick-tier/README.md).

## Read this first: what was and was not measured

- **Machine: the shared 6-vCPU build VM** (Intel Core Skylake-class, 12 GB, Fedora 45 container),
  **headless** (dummy renderer, no GPU, no driver). Engine Godot 4.8-stable .NET, official build
  `6b1d9928daae3867beddb1110a99468b4b09cf34`. C# is the Debug assembly; the C++ extension is the Release
  build from `tools/ci/build-native.sh`.
- **The [reference hardware](../reference-hardware.md) was not available** to this run, and neither was a
  mid-range desktop. The budgets are defined against the reference hardware, so **nothing here is a
  budget verdict**; it is the best evidence available and a ratio against the budget. The runs must be
  repeated there (see [Blockers](#blockers-and-what-is-needed)).
- **Frame cost is not measured.** Headless has no GPU, so no frame p95 against the 33.3 / 50 ms frame
  budgets exists. The presentation numbers below are the CPU side only (C# staging plus the packed copy
  handed to the engine), for the 2D and 3D MultiMesh backends.
- **Not measured, and why:** GC counts (the harness does not record them yet), load time (not recorded by
  these scenarios), CPU/GPU memory high-water per scale (the four unit counts share one process, so RSS
  is per process, see [Memory](#memory)), and the M4-09 demo and its report (**M4-09 is not in the tree**;
  see below). The per-unit legacy `reference_2d`/`reference_3d` workloads were not run at 5k/10k: the
  prototype already spiralled at 2,000 units ([baseline](../baseline/README.md)) and ADR-027 replaced it.
- **Workload.** `simulation_tick` is the M4-08 workload (256×128 grid, a wall with one gap, 1/60 of the units
  re-ordered every tick, 30 Hz tick, snapshot write per tick). It is dimension-independent: simulation is
  a 2D plane for 2D and 3D alike. **Above 5,000 units one thing differs:** 10,000 units do not fit in the
  left half at the 1.5-unit spacing, so the 10k block is 120 columns at 1.0 spacing. The 5k result is
  identical to the M4-08 workload; the 10k result is a denser start and is not strictly the same
  workload.
- Samples: 2 runs × 120 measured frames (10 warm-up) = 240 samples per series, seed 1. Commit `019bd58`
  (`git_commit` of every report).

## Simulation tick (C-20 `simulation_tick`, native kernels)

Per world, per tick: orders, navigation intent, steering, movement, post-step and the snapshot write.
p50 / p95 / p99 in ms. Raw: [runs/simulation_tick](runs/simulation_tick/report.md).

| Units | Total p50 | p95 | p99 | Budget p95 | Result |
|---:|---:|---:|---:|---:|---|
| 1,000 | 5.80 | 9.60 | 10.44 | 8 | miss by 1.6 ms |
| 2,000 | 11.98 | 16.27 | 17.22 | 16.6 | pass (0.3 ms margin) |
| **5,000** | **27.42** | **32.17** | **33.59** | **33.3** | **pass at p95 (1.1 ms margin); p99 is 0.3 ms over** |
| **10,000** | **63.30** | **76.03** | **80.94** | **33.3** | **miss, 2.3× (report only)** |

p95/p50 is 1.17 (5k) and 1.20 (10k): within the 1.5 ratio; p99/p50 is 1.23 and 1.28: within 2.

### Per system (p95, ms)

| Stage | 5,000 | 10,000 | Budget share | 5k share budget (33.3 ms) | 10k vs that budget |
|---|---:|---:|---|---:|---|
| Commands | 0.007 | 0.017 | 5 % | 1.67 | pass |
| Navigation intent (A*) | 20.53 | 44.77 | 35 % | 11.66 | **over at both** |
| Steering + movement | 8.21 + 2.42 = 10.63 | 27.81 + 5.14 = 32.95 | 20 % | 6.66 | **over at both** |
| Post-step | 0.89 | 1.79 | 10 % (other) | 3.33 | pass |
| Snapshot write | 0.66 | 1.31 | 10 % | 3.33 | pass |

The 5k total passes in aggregate, but two stages exceed their frozen share (plan/10 attribution rule):
navigation intent and steering/movement. They are the two C++ kernels' remaining cost. Cost grows
roughly linearly from 5k to 10k for navigation (×2.2) and faster for steering (×3.4 for p95: the denser
10k start makes neighbour lists longer, so part of that is the changed block, not only scale).

### Against the M4-08 decision run (same scenario, before the kernels were wired)

| Units | M4-08 p95 (managed, Debug, VM) | This run, native | Change |
|---:|---:|---:|---:|
| 1,000 | 120.36 ms | 9.60 ms | 12.5× |
| 2,000 | 291.13 ms | 16.27 ms | 17.9× |
| 5,000 | 1,286.98 ms | 32.17 ms | 40× |

A managed (C#) control run at the current commit is in [runs/simulation_tick_managed](runs/simulation_tick_managed/report.md)
(1 run × 30 frames, so thin): 5k p95 214.7 ms, 10k p95 475.2 ms. Navigation intent is the managed
cost (204 / 440 ms); steering is similar to native here (8.0 / 28.6 ms), so the speed-up is in A*.

### Against the M0.5 baseline

The baseline is the legacy GDScript prototype on a different machine and stops at 2,000 units (tick p95
20.8 ms 2D / 44.0 ms 3D). At 2,000 units this scenario is 16.3 ms on a weaker machine. There is no
5k/10k baseline to compare to ([plan/10](../../planning/plan/10-performance-budgets.md) lists it as "not
measured"); the 5k and 10k rows here are the first.

## Presentation, 2D and 3D (C-20 `multimesh_update`, CPU side only)

Cost of writing one snapshot (10 % of the units moved) into the MultiMesh backends. p50 / p95 / p99 in
ms. Headless dummy renderer: **GPU upload and draw are not included.** Raw:
[runs/multimesh_update](runs/multimesh_update/report.md).

| Units | Dim. | Update p50 | p95 | p99 | Snapshot write p95 | Instances |
|---:|---|---:|---:|---:|---:|---:|
| 5,000 | 2D | 0.342 | 0.738 | 0.815 | 0.103 | 5,000 |
| 5,000 | 3D | 0.376 | 0.729 | 0.864 | 0.103 | 5,000 |
| 10,000 | 2D | 0.707 | 1.265 | 1.338 | 0.186 | 10,000 |
| 10,000 | 3D | 0.760 | 1.170 | 1.340 | 0.186 | 10,000 |

Both stay under the 15 % presentation share of a 33.3 / 50 ms frame (5.0 / 7.5 ms) on the CPU side. The
backends hold 10,000 instances under `MAX_INSTANCES` (65,536). This does not say the *frame* passes: that
needs a GPU run. The 2D and 3D simulation costs are the same code path.

## Memory

- Entity storage ([runs/entity_storage](runs/entity_storage/report.md)): 480 KiB at 5k (capacity 8,192) and
  960 KiB at 10k (16,384), against a 512 MiB allowance at 10k.
- Process RSS peak of the `simulation_tick` run (all four worlds, 1k + 2k + 5k + 10k, together): 243 MiB;
  `multimesh_update`: 204 MiB; Godot static memory 84 MiB peak. All are far below the 2 GB budget, but a
  per-scale high-water was not isolated, and GPU memory is 0 headless.

## GC

Not measured: the benchmark harness records no managed GC counts. The simulation steady state
allocates the per-tick order array (`step()`), so a Gen0 count is expected; Gen2 is not known. A GC
counter in the report schema is a follow-up (below).

## What the framework does at 5k and 10k, in plain words

- **5,000 units:** the simulation tick passes the 33.3 ms p95 budget on this weaker VM, narrowly, with
  two stages over their own share. It is a credible scale target pending a GPU frame measurement on the
  reference hardware.
- **10,000 units:** report only, as the budget says. The tick is 76 ms p95 (2.3× the 30 Hz interval): the
  simulation would run at about 0.4× real time on this machine without further work. Memory and
  presentation CPU are not the limit; navigation and steering are.
- 1,000 units narrowly misses its 8 ms tick budget on this VM (9.6 ms) and may pass on the reference hardware.

## Budget misses and follow-ups

The misses are recorded, and the budgets are **not** lowered (plan/10: the budgets target the
architecture). The follow-up issues are to be opened by the maintainer from this list (this change cannot
create issues):

1. **10k tick over budget** (76.0 vs 33.3 ms): per-stage work on navigation intent (path request
   batching/caching, time-sliced queries) and steering.
2. **Navigation intent and steering/movement exceed their frozen shares at 5k** (20.5 vs 11.7 ms; 10.6
   vs 6.7 ms).
3. **Repeat this report on the reference hardware and on a mid-range desktop, with a GPU and a window**,
   and add frame p50/p95/p99.
4. **Add GC counts and load time to the C-20 report** (and a per-scale memory high-water).
5. **M4-09 demo and report are absent** from the tree (issue #104 is closed): re-run this report against
   them when they land, and give the 10k scenario its own workload version.

## Console decision

**Decision: deferred.** Console support is **not** promised, and not experimental either: nothing was
validated.

- **Validated:** nothing on a console. No console dev kit, vendor SDK, or export template was available to
  this run (they are under NDA and not obtainable without a licensed developer account), and
  purchasing hardware or licenses is out of scope.
- **What is known without access:** Godot does not ship console export in the open-source distribution;
  consoles go through third-party or vendor-licensed ports. The extension and the .NET runtime are the
  open points: ADR-022 requires per-console .NET and GDExtension validation.
- **What the framework needs on a console:** the .NET runtime for the C# core (`RTSFramework`), the C++
  GDExtension rebuilt for the console toolchain (the native kernels are required, ADR-026, and the managed
  fallback is about 6–7× slower at 5k and 10k in the control run), and the simulation staying within the 33.3 ms tick.
- **Exact requirements to move to "experimental"** (blocker, kind: access): (1) a console target and a
  port/export path with a licensed developer account; (2) confirmation that the port supports Godot 4.8
  .NET and GDExtension; (3) build of `cohors_native` for that toolchain; (4) a run of this report on the
  console hardware; (5) per-platform budgets, which plan/10 sets during this validation. "Supported"
  additionally needs a CI or reproducible export.
- Until then the product says: desktop (Windows, Linux, macOS) is supported; consoles are a goal that is
  not promised.

## Blockers and what is needed

| Blocker | Kind | Needed |
|---|---|---|
| Reference hardware run | access | The Ryzen 9 5900X / RX 7900 XTX machine, windowed 1280×720, `tools/benchmarks/run-baseline.sh`-style runs |
| Mid-range desktop | access | A representative mid-range desktop (e.g. 6-core CPU, mid-range GPU) with a GPU driver recorded |
| Console export | access | Dev kit, SDK, and licensed export path for at least one console |
| Release link | external | M7-04 (release pipeline) and M7-03 (changelog) are not in the tree; the link below is in `CHANGELOG.md` and moves into the `0.1.0` release notes when that lands |

## Reproduce

```sh
tools/ci/build-native.sh -DGODOTCPP_USE_STATIC_CPP=OFF && tools/ci/godot-import.sh
godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
    --scenario simulation_tick --seed 1 --warmup 10 --frames 120 --runs 2 --out /tmp/scale/simulation_tick
# also: --scenario multimesh_update, --scenario entity_storage;
# COHORS_TICK_BACKEND=managed for the C# control run.
```

## Release notes entry

> **Scale report (M7-05).** At 5,000 units the simulation tick measures 32.2 ms p95 against a 33.3 ms
> budget on a 6-vCPU VM; 10,000 units measure 76.0 ms (report only). Frame cost, GC, and the reference
> hardware are not yet measured. Console support is deferred: nothing was validated on a console.
> [Full report](docs/performance/scale/README.md).
