# Crowd report: 1,000 units through a choke point (M3-09)

1,000 units cross a wall through one gap and come back, in 2D and 3D, with the framework's own
movement path: grid paths (C-07), the `MovementSystem` (C-09), neighbour lists from the spatial index
(C-10), native or C# steering, and a grid `FormationLayout` placed by `FormationAssignment` (C-11) for
every group order. This report records the route result, the frame and tick percentiles, the cost per
phase, and memory, for both steering backends, against the approved budgets
([plan/10](../../planning/plan/10-performance-budgets.md)) and the M0.5 baseline.

**Result in one paragraph.** The route is correct: all 1,000 units finish both legs, with no failure
and no deadlock, in 2D and 3D, with either backend (after the fix described under
[A deadlock this run found](#a-deadlock-this-run-found)). **The 1k tick budget is missed**: tick p95 is
12.5–14.9 ms in 2D and 15.2–18.3 ms in 3D against 8 ms, on this VM. The 1k memory budget passes with a
wide margin. The frame budget passes only as a headless number, which excludes rendering, so it is not
a verdict (see [Frame](#frame-and-the-headless-caveat)). Steering is not what costs the time: the
per-unit GDScript layer (`gather` and `apply`) is 7.8–9.1 ms of p95. The follow-up that addresses it is
M4-02 / M4-04 / M4-05 (see [Budget miss](#budget-miss-and-the-follow-up)).
The bound attribute variant and the 2,000-unit crowd (#357) are under
[Bound variant and 2,000 units](#bound-variant-and-2000-units-357).

**On the reference hardware (2026-12-24), the 1k tick budget passes**: after the M4 snapshot and
MultiMesh work and the #357 fix, tick p95 at 1,000 units is 6.77–6.84 ms in 2D and 7.30–7.73 ms in 3D
against 8 ms, bound and unbound. At 2,000 units 2D passes (14.86–16.01 ms against 16.6) and 3D misses by
0.5–1.5 ms (17.12–18.06 ms). See [Reference hardware rerun](#reference-hardware-rerun-2026-12-24). The VM
numbers below are kept as the M3 record.

## The workload

Defined in `godot/demo/crowd/crowd_world.gd` (`CrowdWorld`, `WORKLOAD_VERSION` 1). It is fixed: a
change to it invalidates earlier reports and must bump the version. The reference workload was not
tuned to pass.

| Part | Value |
|---|---|
| Map | 128 × 72 grid of 1-unit cells; a 2-cell wall at x = 63–64 with one 8-cell gap centred on the map; the map edge is the only other wall |
| Units | 1,000; `UnitEntity2D` in 2D and `UnitEntity` (x, z plane) in 3D; same code on both |
| Spawn | a block of 25 rows on the left, 1 unit apart, with a seeded ±0.2 jitter (`--seed`) |
| Orders | one group order per leg: a `GRID` `FormationLayout` (spacing 1.1, 25 ranks) placed around (98, 36) facing +x; the next leg orders the crowd back to (30, 36) the same way |
| Movement | `max_speed` 4, `max_acceleration` 20, `agent_radius` 0.4, `separation_radius` 1.0, `arrival_radius` 2.0; fixed 30 Hz tick |
| Camera | fixed: a `Camera2D` framing the map; a `Camera3D` at (64, 78, 98) looking at (64, 0, 36), fov 45 |
| Deadlock | a leg not over after 120 simulated seconds, or any unit that fails its order, fails the run |

A leg ends when every unit has emitted `movement_finished` or `movement_failed`. The report manifest
records every leg (ticks, units finished, units failed) and `route_complete`. It also records `movement_states`
(idle, pending path, moving) so scale runs can confirm the population reached its intended active state after warm-up.

## Method

- Scenarios `crowd_2d` and `crowd_3d` (`godot/benchmarks/scenarios/`), through the M0.5 harness and the
  C-20 report schema. One scenario tick is one fixed 30 Hz world tick, so the harness's *tick* time is
  the whole crowd update. The `MovementSystem` reports where each step went
  (`MovementSystem.get_step_timings()`); the phases are the report's systems.
- Seed 1, 1,000 units, 30 warm-up frames and 2,800 measured frames, 3 runs in one process (8,400 samples
  per series; 2,800 frames cover two legs of about 1,200 ticks).
- Commit `d7a95a2` (the `git_commit` of every report in `runs/`; later commits only add docs).
- Engine Godot 4.8-stable .NET (`6b1d9928d`), the C++ extension built in the debug template
  (`libcohors_native.linux.template_debug`, as the repository builds it).
- **Machine: the shared 6-vCPU build VM** (Intel Skylake-class, 12 GB, Fedora 45 container), **headless**.
  It is not the [reference hardware](../reference-hardware.md): absolute numbers are not the budget
  verdict the reference machine would give. The legacy comparison below was run on the same VM so the
  two are comparable with each other.

Reproduce (from the repository root; needs the extension for `native`, see
[docs/native/README.md](../../native/README.md)):

```sh
godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
    --scenario crowd_2d --seed 1 --warmup 30 --frames 2800 --runs 3 \
    --steering native --out /tmp/crowd/2d_native        # or managed; crowd_3d for 3D
```

`--steering auto|managed|native` is the comparison switch (it sets `MovementProfile.steering_backend`
for every unit; `auto` is native when the extension is loaded). `--units N` runs a smaller crowd.
In the windowed demo (`demo/crowd/crowd_2d.tscn`, `crowd_3d.tscn`) the `S` key switches the backend
while running. A windowed run on the reference machine (the method in
[reference-hardware.md](../reference-hardware.md)) is the one that gives the frame verdict.

## Results

All runs: 1,000 units, seed 1. Raw reports: [`runs/`](runs/).

### Route

| Run | Backend (steering / index) | Leg 1 | Leg 2 | Failed | Deadlock |
|---|---|---|---|---|---|
| 2D | managed / managed | 1,200 ticks, 1,000 of 1,000 | 1,232 ticks, 1,000 of 1,000 | 0 | no |
| 2D | native / native | 1,200 ticks, 1,000 of 1,000 | 1,232 ticks, 1,000 of 1,000 | 0 | no |
| 3D | managed / managed | 1,200 ticks, 1,000 of 1,000 | 1,232 ticks, 1,000 of 1,000 | 0 | no |
| 3D | native / native | 1,200 ticks, 1,000 of 1,000 | 1,232 ticks, 1,000 of 1,000 | 0 | no |

A leg takes 40–41 simulated seconds. The leg lengths are the same for every run, so the native
and C# paths produce the same crowd motion at this scale (the kernels are equal within 1e-4; see
[movement.md](../../movement.md#native-steering-m3-05)).

### Tick and frame (ms)

| Run | Tick p50 | Tick p95 | Tick p99 | Frame p50 | Frame p95 | Frame p99 |
|---|---:|---:|---:|---:|---:|---:|
| 2D managed | 11.39 | **14.86** | 17.88 | 11.49 | 14.97 | 17.99 |
| 2D native | 10.48 | **12.49** | 16.70 | 10.58 | 12.61 | 16.81 |
| 3D managed | 13.81 | **18.29** | 22.25 | 13.91 | 18.40 | 22.35 |
| 3D native | 12.06 | **15.24** | 19.36 | 12.16 | 15.36 | 19.48 |

### Crowd update cost by phase, p95 (ms)

`MovementSystem.step()` phases, summed over the one profile group:

| Phase | What it is | 2D managed | 2D native | 3D managed | 3D native |
|---|---|---:|---:|---:|---:|
| paths | path queries (C-07) | 1.07 | 1.04 | 1.21 | 1.12 |
| gather | per-unit cursors and packing, in GDScript | 3.02 | 3.07 | 3.31 | 3.31 |
| neighbors | spatial-index batch update and query (C-10) | 2.81 | **1.15** | 3.06 | **1.15** |
| steering | desired velocities (C-09) | 1.41 | **0.17** | 1.57 | **0.17** |
| integrate | batch integration | 0.33 | 0.32 | 0.35 | 0.35 |
| clamp | walkability clamp (one `clamp_moves` call) | 1.17 | 1.17 | 2.49 | 2.41 |
| apply | per-unit adapter writes and signals, in GDScript | 4.81 | 4.91 | 5.62 | 5.76 |

### Memory

| Run | RSS peak | Static memory peak |
|---|---:|---:|
| 2D managed / native | 215 / 226 MiB | 94 / 101 MiB |
| 3D managed / native | 216 / 222 MiB | 93 / 101 MiB |

Load (setup to the first tick): 60–82 ms.

## Against the budgets

Budgets for 1k units (plan/10): frame p95 16.6 ms, tick p95 8 ms, memory 512 MB; p95 ≤ 1.5 × p50 and
p99 ≤ 2 × p50.

| Metric | Budget | 2D (managed / native) | 3D (managed / native) | Verdict |
|---|---|---|---|---|
| Tick p95 | 8 ms | 14.86 / 12.49 | 18.29 / 15.24 | **miss**: +4.5 to +6.9 ms (2D), +7.2 to +10.3 ms (3D) |
| Frame p95 (headless, no render) | 16.6 ms | 14.97 / 12.61 | 18.40 / 15.36 | not a verdict (no rendering); 3D managed exceeds it even so |
| Memory (RSS peak) | 512 MB | 215 / 226 MiB | 216 / 222 MiB | pass, +286 MiB margin |
| Tick p95 / p50 | ≤ 1.5 | 1.30 / 1.19 | 1.32 / 1.26 | pass |
| Tick p99 / p50 | ≤ 2 | 1.57 / 1.59 | 1.61 / 1.61 | pass |
| Route | all units finish | 1,000 / 1,000 | 1,000 / 1,000 | pass |

The p99 is the leg start: the 1,000 path queries are answered over several ticks, and `paths` reaches
7–8 ms at p99.

## Against the baseline

The [M0.5 baseline](../baseline/README.md) measures the legacy `NavigationAgent` movement on the
reference hardware with a different workload (random destinations on the reference map, the physics
step at 60 Hz), so it is not the same scene. Two comparisons:

| Tick p95 at 1,000 units | 2D | 3D | Where |
|---|---:|---:|---|
| M0.5 baseline (published) | 8.18 | 10.54 | reference hardware, windowed |
| Legacy movement at the M0.5-02 commit (`a0f0ba9`), re-run | 15.40 | 19.06 | this VM, headless: [`runs/same-vm-base_2d`](runs/same-vm-base_2d/), [`runs/same-vm-base_3d`](runs/same-vm-base_3d/) |
| Crowd, M3 movement path (native) | 12.49 | 15.24 | this VM, headless |

The legacy and crowd runs were taken at different times on a shared VM, whose load varies by 10–20 % between runs. With that caveat, the M3 path with native steering is about 19 % (2D) and 20 % (3D) faster at the tick p95 than the legacy movement, while moving a denser, harder crowd (one choke point instead of an open map); with C# steering it is only 3–4 % faster. The legacy frame series
is not comparable: it is the uncapped frame, decoupled from the 60 Hz physics step. The legacy memory
was 192 / 214 MiB RSS peak; the crowd's is 226 / 222 MiB.

## Native and C# steering

Both are measured, in both dimensions. Native cuts the steering stage from 1.41 to 0.17 ms (2D) and
1.57 to 0.17 ms (3D) at p95, and the neighbour lists from 2.81 to 1.15 ms and 3.06 to 1.15 ms, because the
spatial index follows the steering backend (the C++ index when native). Together that is 2.9 ms (2D) and
3.3 ms (3D) at p95, and the whole tick p95 drops by 2.4 ms (2D, −16 %) and 3.0 ms (3D, −17 %). The
two backends produce the same crowd motion (the same leg lengths). Native is the one that matters at this
density: the neighbour lists are now the third-largest cost, because rows are ordered by distance and
the jam is dense.

## Bound variant and 2,000 units (#357)

The crowd scenarios take `--variant bound`: `CrowdWorld.bound_attributes` binds an `AttributeBridge` to the
`MovementSystem` (#342) and gives every unit a ×1.0 `movement_speed` modifier, so every unit takes the
attribute read path and the crowd moves exactly as unbound (the same leg lengths;
`test_the_bound_variant_moves_exactly_as_unbound`). `--units` now goes up to 2,048. A `FormationLayout`
places at most 1,024 slots and 2,000 units do not fit the 128 × 72 map, so above 1,024 units the map stacks
a second copy of the reference lane on y, behind a 2-cell wall. Each lane has its own wall, gap, spawn block
and group order, and the crowd is split evenly (2,000 units = two lanes of 1,000). The divider keeps the two
lanes more than a separation radius apart. With one lane the workload is the unchanged version 1 workload:
the 1k legs are 1,200 / 1,232 ticks, as above. The manifest records `variant`, `map.lanes` and the map size.

**Method.** Native steering, seed 1, 30 warm-up and 2,800 measured frames, 2 runs per process (5,600 samples
per series; two legs), 2D and 3D, headless on the shared 6-vCPU build VM (not the reference hardware;
Godot 4.8-stable .NET, Debug C#, the native extension from `native/build`). "Before" is commit `c634a90`
(the variant without the fix below), "after" is `c4dc98c`. Both trees were built side by side and run
interleaved, one process at a time. The before reports say `git_commit: unknown` because they ran from a
`git archive` copy. Raw reports: [`runs/bound-357/`](runs/bound-357/).

```sh
godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
    --scenario crowd_2d --seed 1 --warmup 30 --frames 2800 --runs 2 \
    --units 2000 --steering native --variant bound --out /tmp/crowd/2d_2000_bound
```

The VM was slower during this run than during the original report (the 1k unbound tick p50 is about
14.5 ms here against 10.5 ms above). Compare rows within this table, not with the earlier tables.

| Dim | Units | Variant | Tree | Tick p50 | Tick p95 | Tick p99 | Gather p50 | Gather p95 | Legs (ticks) |
|---|---:|---|---|---:|---:|---:|---:|---:|---|
| 2D | 1,000 | unbound | before | 14.40 | 25.42 | 33.41 | 3.37 | 6.31 | 1,200 / 1,232 |
| 2D | 1,000 | unbound | after | 15.14 | 21.40 | 29.32 | 3.65 | 5.11 | 1,200 / 1,232 |
| 2D | 1,000 | bound | before | 20.59 | 29.11 | 38.50 | **6.53** | 9.31 | 1,200 / 1,232 |
| 2D | 1,000 | bound | after | 13.99 | 18.20 | 22.55 | **3.44** | 4.33 | 1,200 / 1,232 |
| 2D | 2,000 | unbound | before | 29.95 | 35.27 | 41.17 | 7.18 | 8.31 | 1,226 / 1,280 |
| 2D | 2,000 | unbound | after | 28.28 | 35.31 | 41.36 | 6.87 | 8.42 | 1,226 / 1,280 |
| 2D | 2,000 | bound | before | 32.73 | 39.69 | 45.51 | **10.29** | 12.17 | 1,226 / 1,280 |
| 2D | 2,000 | bound | after | 31.11 | 37.47 | 42.95 | **7.70** | 9.16 | 1,226 / 1,280 |
| 3D | 1,000 | unbound | before | 14.61 | 17.95 | 23.43 | 3.17 | 3.83 | 1,200 / 1,232 |
| 3D | 1,000 | unbound | after | 14.51 | 18.40 | 23.02 | 3.16 | 3.90 | 1,200 / 1,232 |
| 3D | 1,000 | bound | before | 18.11 | 21.81 | 29.41 | **5.07** | 6.08 | 1,200 / 1,232 |
| 3D | 1,000 | bound | after | 14.80 | 18.03 | 23.59 | **3.43** | 4.00 | 1,200 / 1,232 |
| 3D | 2,000 | unbound | before | 32.20 | 37.80 | 44.25 | 7.10 | 8.27 | 1,226 / 1,280 |
| 3D | 2,000 | unbound | after | 30.77 | 37.87 | 42.83 | 6.90 | 8.11 | 1,226 / 1,280 |
| 3D | 2,000 | bound | before | 32.84 | 42.84 | 48.11 | **9.53** | 12.09 | 1,226 / 1,280 |
| 3D | 2,000 | bound | after | 31.33 | 37.96 | 45.00 | **7.07** | 8.46 | 1,226 / 1,280 |

Every run finished both legs with every unit, with no failure and no deadlock. RSS peak is 221–226 MiB at
1k and 239–241 MiB at 2k.

**Against the budgets** (plan/10; tick p95 8 ms at 1k, 16.6 ms at 2k; memory 512 MB / 1 GB):

| Scale | Budget | Unbound (2D / 3D, after) | Bound (2D / 3D, after) | Verdict |
|---|---|---|---|---|
| 1k tick p95 | 8 ms | 21.40 / 18.40 | 18.20 / 18.03 | **miss**, bound and unbound alike (the known M3 miss above) |
| 2k tick p95 | 16.6 ms | 35.31 / 37.87 | 37.47 / 37.96 | **miss**, about 2.2×, bound and unbound alike |
| Memory | 512 MB / 1 GB | 225 / 223, 240 / 239 MiB | 222 / 221, 241 / 240 MiB | pass |

**The bound cost, and the fix.** Before the fix, binding every unit cost 1.7–3.2 ms of `gather` p50 at 1k
and 2.4–3.1 ms at 2k. That is every tick, though nothing changed: each tick packed every unit's `entity_id` in
GDScript (`UnitMover.get_entity_id()`, a property read through the host) and made one `resolve_limits` call
per group. The `MovementSystem` now keeps each group's resolved limits and per-unit scale. It reads them again
only when the attribute set's revision changes, a unit registers or unregisters (the only way its entity ID
changes), the group's units change, the profile is edited, or `bind_attributes` is called. The scale is
applied in the existing per-unit adjust loop instead of a loop of its own. After the fix, bound `gather` is
within 0.3 ms of unbound at 1k and 0.2–0.8 ms at 2k (the per-unit `max_speed` write and scale that remain).
This is within the VM's run-to-run spread: the two unbound rows differ by up to 0.3 ms. A tick that changes
a modifier still pays one full read for that tick.

**The 2k budget miss is not the binding.** The unbound 2k crowd already misses 16.6 ms by about 2×. The time is
the same per-unit GDScript layer as at 1k (`gather` about 7 ms and `apply` about 13 ms of p95 at 2k), and the
follow-up is the one under [Budget miss and the follow-up](#budget-miss-and-the-follow-up) (M4-02 to M4-05).
Binding attributes no longer adds a measurable share to it. A reference-hardware run is still needed for the
budget verdict. Benchmarks never run in CI (M0.5-04); `test_crowd_world.gd` covers the bound variant and the
two-lane build at smoke size.

## Reference hardware rerun (2026-12-24)

The same crowd workload (version 1, one lane at 1k, two lanes at 2k), rerun on the
[reference hardware](../reference-hardware.md) (Ryzen 9 5900X, RX 7900 XTX) at commit `dc9ba35`: Godot
4.8-stable .NET, Debug C#, native steering, seed 1, 30 warm-up and 2,800 measured frames, 2 runs per
process, headless, one process at a time. Raw reports: [`runs/reference-2026-12-24/`](runs/reference-2026-12-24/).

| Dim | Units | Variant | Tick p50 | Tick p95 | Gather p95 | Apply p95 | Budget (tick p95) | Verdict |
|---|---:|---|---:|---:|---:|---:|---:|---|
| 2D | 1,000 | unbound | 5.58 | 6.84 | 1.53 | 2.46 | 8 ms | pass |
| 2D | 1,000 | bound | 5.69 | 6.77 | 1.57 | 2.42 | 8 ms | pass |
| 3D | 1,000 | unbound | 6.51 | 7.30 | 1.46 | 2.65 | 8 ms | pass |
| 3D | 1,000 | bound | 6.60 | 7.73 | 1.58 | 2.79 | 8 ms | pass |
| 2D | 2,000 | unbound | 11.77 | 16.01 | 3.84 | 5.90 | 16.6 ms | pass |
| 2D | 2,000 | bound | 11.61 | 14.86 | 3.42 | 5.51 | 16.6 ms | pass |
| 3D | 2,000 | unbound | 13.46 | 18.06 | 3.83 | 6.82 | 16.6 ms | **miss** by 1.5 ms |
| 3D | 2,000 | bound | 13.48 | 17.12 | 3.64 | 6.17 | 16.6 ms | **miss** by 0.5 ms |

Every run finished both legs with every unit. RSS peak is 238–241 MiB at 1k and 245–257 MiB at 2k (budgets
512 MB / 1 GB: pass). Binding the attribute costs nothing measurable here (the bound runs are within run
noise of unbound, two of four faster). The 3D 2k miss is the same per-unit node layer as the M3 miss, at
twice the units: `gather` + `apply` are 10–11 ms of p95. Node-per-unit crowds above 1k should use the
snapshot and MultiMesh path (the [5k simulation demo report](../simulation-demo/README.md)); the frame series is still
headless and gives no frame verdict (see [Frame](#frame-and-the-headless-caveat)).

## Batched movement, up to 10,000 units (#568)

The `MovementSystem` keeps the per-unit state in C# and steps each group in one call
([movement.md](../../movement.md#per-unit-state-568)), and the crowd scenarios now take up to 10,240 units,
one reference lane per 1,024. Up to 2,048 units the workload is unchanged.

**These numbers are indicative, not a budget verdict.** They come from Windows 10.0.26300 on the same CPU
model as the reference machine (Ryzen 9 5900X), headless, with ordinary desktop load: Godot 4.8-stable .NET,
Debug C#, native steering, unbound, seed 1, 30 warm-up and 2,800 measured frames, one run per row. The reports
name commit `b24c943`: "before" is that commit, and "after" is the #568 change on top of it. Raw reports:
[`runs/batch-568-windows/`](runs/batch-568-windows/).

| Dim | Units | Tree | Tick p50 | Tick p95 | Tick p99 | Budget (tick p95) | Legs (ticks) |
|---|---:|---|---:|---:|---:|---:|---|
| 3D | 2,000 | before | 16.18 | 25.25 | 33.16 | 16.6 ms | 1,226 / 1,280 |
| 3D | 1,000 | after | 1.48 | 2.03 | 6.13 | 8 ms | 1,200 / 1,232 |
| 2D | 1,000 | after | 1.39 | 1.87 | 5.62 | 8 ms | 1,200 / 1,232 |
| 3D | 2,000 | after | 2.98 | 3.95 | 9.56 | 16.6 ms | 1,226 / 1,280 |
| 2D | 2,000 | after | 2.83 | 3.88 | 8.97 | 16.6 ms | 1,226 / 1,280 |
| 3D | 5,000 | after | 7.78 | 12.11 | 14.93 | 33.3 ms | 1,275 / 1,355 |
| 2D | 5,000 | after | 7.41 | 11.58 | 15.47 | 33.3 ms | 1,275 / 1,355 |
| 3D | 10,000 | after | 17.16 | 22.48 | 25.66 | 33.3 ms | 1,350 / 1,377 |
| 2D | 10,000 | after | 16.99 | 22.98 | 26.17 | 33.3 ms | 1,350 / 1,377 |

Every unit finished both legs in every run. Phase p95 in 3D, in ms (the native steering call now includes the
neighbour query, so `neighbors` is 0):

| Units | Tree | paths | gather | neighbors | steering | integrate | clamp | apply |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 2,000 | before | 1.88 | 5.59 | 1.63 | 0.19 | 0.70 | 3.75 | 10.61 |
| 2,000 | after | 0.00 | 0.31 | 0 | 0.89 | 0.63 | 0.51 | 1.51 |
| 10,000 | after | 6.46 | 2.73 | 0 | 5.18 | 3.11 | 2.50 | 8.55 |

- **Same motion.** Positions, rotations, velocities, path cursors, and the order of signals were compared bit
  for bit with the earlier code over 900 ticks, in four runs of 200 and 300 units (2D and 3D, native and managed
  steering, bound and unbound): no difference.
- **Garbage collection.** In C#, over 400 ticks at 10,000 units in 3D, returning the neighbour rows to managed
  code allocated 1,302 KB per tick, with 53 Gen2 collections. Keeping them in C++ leaves 88 KB per tick and 1.
  At 2,000 and 5,000 units there were none.
- **Still over a ratio.** p99 is above 2 × p50 at 1,000 and 2,000 units. It is the start of a leg, when the path
  queries of the group order run on the main thread (`paths`); #551 moves them to worker threads.
- **Open.** The reference-machine run, and a windowed run for the frame budget.

## A deadlock this run found

The first complete run on the merged code did not finish: 940 of 1,000 units reached the far side and
the leg timed out at 120 s (`deadlock: leg 1 not over ...`), with the C# and the C++ backend alike. 58
units sat in two blobs against the wall face, far from the gap, moving at 0.15 units/s against a speed
of 4. The cause was a system flaw, not the workload: the stuck-prevention side-step (M3-02) forces a unit
that moves slowly to step sideways for 15 ticks. A unit squeezed by a compressed crowd is slow because
of its neighbours, and the forced step across the crowd and into the wall kept the blobs locked.
Disabling the side-step let all 1,000 finish.

**Fix (system, not workload):** the `MovementSystem` hands each `UnitMover` its neighbour count from the
batch it already built, and a stuck unit with neighbours inside its separation radius skips the
side-step. A lone unit in a corner still side-steps (`test_stuck_prevention_frees_a_pinned_unit`); the
new `test_a_stuck_unit_in_a_crowd_does_not_side_step` fails without the fix. The workload, the profile,
and the budgets are unchanged.

## Budget miss and the follow-up

The tick p95 misses 8 ms in both dimensions. It is documented here and is not hidden by changing the
workload or the budget.

**Attribution.** Against the frozen per-system shares of the 8 ms (plan/10):

| Stage (share) | Allowed | Measured p95 (2D native / 3D native) |
|---|---:|---|
| navigation: paths + clamp (35 %) | 2.8 ms | 2.2 / 3.5 ms (3D is over: the navmesh clamp) |
| movement, steering, separation: neighbors + steering + integrate (20 %) | 1.6 ms | 1.6 / 1.7 ms (at the share) |
| other tick work: gather + apply, the per-unit GDScript and node writes (10 %) | 0.8 ms | **8.0 / 9.1 ms: 10× to 11× over** |

The C++ stages that M3 ported sit at their share (managed C# is 3× over it: 4.6–5.0 ms). The miss is the per-unit
GDScript layer around them: `UnitMover.begin_tick` / `steering_target` / `end_tick` and the adapter's
`global_position` and `global_rotation` writes on a node per unit, about 8–9 µs per unit per tick. The
[M3-02 notes](../../movement.md) already name it: "the rest is per-unit GDScript and transform writes.
The M4 snapshot path ... replace[s] that work". No M3 change removes it without making a second
movement path.

**Follow-up (existing tasks, not new scope):**

- **M4-02** (SoA entity storage) and **M4-03** (snapshot buffer) move position, velocity, and facing
  out of one node per unit, which ends `gather`.
- **M4-04** / **M4-05** (presentation adapters, MultiMesh) replace the per-node transform writes with
  one batched write, which ends `apply`.
- **M4-01** (fixed tick) removes the 60 Hz physics catch-up from the frame series.
- **M4-08** decides the tick tier from this kind of measurement, and **M4-09** repeats the crowd report
  at 5,000 units on the reference hardware. The 3D `clamp` (2.0 ms against 1.0 ms in 2D) is navmesh
  `clamp_moves` cost; navigation (M2) owns it, and its share of the budget holds.

A rerun of this report after M4-05 is the check that the miss is closed.

## Frame and the headless caveat

The frame series here is the process frame of a headless engine: it has no rendering, so it equals the
tick plus engine overhead. The 1k frame budget (16.6 ms, 60 FPS) is for the reference scene with
rendering. The crowd scenes draw primitives only (triangles, capsules, no art), but a windowed
reference-hardware run is needed for a frame verdict; until then this report claims none. The demo
scenes run windowed.

## CI smoke

`tests/gdscript/test_crowd_world.gd` runs the same world at 60 units in 2D and 3D (C# and C++
steering) through two legs, checks that the same seed repeats exactly and that a leg that does not
finish is reported as a deadlock, and runs both scenarios through `setup` / `tick` / `get_manifest`.
The suite takes about 5 s, with a 30 s limit asserted per route. CI runs no benchmarks (M0.5-04); the
1,000-unit numbers are produced with the command above.

## The legacy `NavigationAgent` fallback

Removed. The addon and demos contain no `NavigationAgent2D` / `NavigationAgent3D` node or code: the
prototype's agent-driven path went in M3-02, and the agent nodes in the unit scenes in M3-08.
`tools/ci/check-legacy-patterns.sh` now fails the build if one comes back. The crowd comparison above
passes on the route for both the native and the C# path, which was the condition for removing it. One
use remains on purpose: the benchmark-only `ReferenceActor2D` under `godot/benchmarks/` still carries a
`NavigationAgent2D`, because `reference_2d` is the recorded baseline's 2D stand-in for the legacy
movement ([benchmarks.md](../../benchmarks.md)); it is not a fallback of any framework or demo code.
