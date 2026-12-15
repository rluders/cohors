# M0.5 baseline — interpretation

Baseline of the **GDScript prototype addon** on the reference workloads (M0.5-02), before any
optimization. The data:

- [`report.md`](report.md): rendered tables;
- [`report.json`](report.json): aggregate (`cohors.baseline_report` v1);
- [`runs/`](runs/): every measured run's C-20 report, with its manifest.

The method is in [docs/benchmarks.md](../../benchmarks.md#baseline-m05-02) and the workloads in
[Reference workloads](../../benchmarks.md#reference-workloads-m05-01).

- **Engine:** Godot 4.8-stable .NET (official, `6b1d9928d`).
- **Machine:** AMD Ryzen 9 5900X, Radeon RX 7900 XTX (RADV, Vulkan 1.4.328), 64 GB RAM, Fedora 43
  (Wayland session, Godot on XWayland).
- **Display:** 1280×720 window, vsync off, uncapped.
- **Runs:** per scale, 1 discarded warm-up run plus 3 measured runs of at least 10 s each, seed 1.
- **Commits:** 2D runs at `03be695`, 3D runs at `8da8e34`. Only the baseline shell script differs
  between them; the Godot code is identical.

## Dominant costs

| Units | 2D tick p50 (ms) | 2D nav+phys / movement (ms) | 3D tick p50 (ms) | 3D nav+phys / movement (ms) | Render CPU / GPU, 3D (ms) |
|---:|---:|---|---:|---|---|
| 100 | 0.66 | 0.56 / 0.09 | 1.06 | 0.91 / 0.14 | 0.05 / 0.09 |
| 500 | 2.62 | 2.23 / 0.37 | 3.70 | 3.10 / 0.57 | 0.07 / 0.29 |
| 1,000 | 6.40 | 5.57 / 0.78 | 8.81 | 7.34 / 1.44 | 0.19 / 0.52 |
| 2,000 | 15.77 | 14.05 / 1.61 | 29.58 | 26.01 / 3.51 | 1.36 / 0.99 |

1. **Navigation and physics dominate at every scale, in both dimensions: 85–89 % of the step.** At
   2,000 units the navigation monitor's worst second is 19 ms in 2D and 44 ms in 3D, which matches
   the navigation-and-physics share. Most of that is the per-unit `NavigationAgent` with RVO
   avoidance: `neighbor_distance` 100 m and `max_neighbors` 100 make every agent consider up to 100
   neighbours. It also includes the `velocity_computed` callbacks, which call `move_and_slide` per
   unit. Cost grows faster than linearly: ×2 units costs ×2.5 (2D) and ×3.5 (3D) from 1,000 to
   2,000.
2. **Movement scripts** (`UnitEntity._physics_process` and the state machines) cost about 0.8 µs
   per unit in 2D and about 1.4–1.8 µs per unit in 3D. They grow linearly and are second at every
   scale.
3. **Rendering is minor:** at most 1.4 ms CPU and 1.0 ms GPU per frame at 2,000 units. The 3D units
   are capsules with no animation, vision, or HUD.
4. **3D at 2,000 units falls into the physics catch-up spiral.** A 29.6 ms step is longer than the
   16.7 ms step period at 60 Hz, so the engine runs its maximum of 8 steps per frame. It records
   2,400 steps per 300 frames, frames take about 240 ms (4 FPS), and the simulation advances at
   about 0.55× real time.
5. **2D at 2,000 units sits at the edge.** A 15.8 ms step is just inside 16.7 ms, so frames swing
   between one step and catch-up bursts: frame p50 is 16 ms but p95 is 148 ms.
6. **Memory** grows by about 25 KB of static memory per 2D actor and about 48 KB per 3D unit; RSS
   is 337 MiB (2D) and 427 MiB (3D) at 2,000 units. GC is not applicable (GDScript only).
7. **Load** (setup to all units spawned) stays under 0.3 s at every scale.

**At 2,000 units the dominant system is navigation and physics:** in 3D it alone exceeds the 60 Hz
step budget, and in 2D it consumes 84 % of it. Movement scripts are a distant second, and rendering
is not a factor at these scales.

## Reading the frame numbers

Frames are uncapped and decoupled from physics steps. Up to about 1,000 units most frames run no
physics step, so frame p50 (≤ 1 ms) shows render-only frames. The frames that do carry a step show
up in p95/p99, which track the tick. **Use tick time for simulation budgets and frame p95/p99 for
frame budgets.** Frame p50 is only meaningful once the tick approaches the step period.

## Run-to-run agreement (tolerance 10 %)

| Scale | Spread | Cause |
|---|---|---|
| 2D 500 | tick 13.5 % | Small absolute values: per-run tick p50 is 2.56, 2.62, and 2.92 ms. One slower run, from background scheduling on a desktop session. |
| 3D 500 | tick 12.4 % | Same cause: per-run tick p50 is 3.60, 3.70, and 4.05 ms. |
| 2D 2,000 | frame 18.8 % | Bimodal frames at the step-period edge (point 5): whether a frame carries one step or a catch-up burst decides p50. The tick spread at the same scale is 9.9 %. |

Every other scale agrees within 3.0 % (frame) and 7.4 % (tick). The out-of-tolerance cells are
noise in small values or a bimodal regime, not a measurement fault. Budgets (M0.5-03) should
therefore use tick p50/p95 and frame p95/p99, not frame p50.

## Exercised, partly exercised, and absent

- **Navigation, avoidance, movement, physics (`move_and_slide`), rendering, memory:** fully
  exercised.
- **Vision, selection, animation, GC:** not exercised; `report.md` states why for each. Vision in the
  legacy addon only processes the scene-defined `revealed_units` group, which most units in the demo
  do not join, so even the demo would only partly exercise it.
- **The 3D workload also pays for legacy state-machine logging** (`print`/`print_debug` on every
  state change, at spawn and on each leg). The 2D actor does not log.
- **The 2D numbers come from the synthetic actor,** not production 2D movement (M3).

## Reproduce

```sh
FRESH=1 tools/benchmarks/run-baseline.sh   # GODOT defaults to `godot` on PATH (must be 4.8-stable .NET)
```

Keep each benchmark window visible. The compositor throttles hidden windows, and the harness then
fails the run, which the script resumes.
