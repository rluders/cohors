# Battlefield marks cost (#377)

Raw output: [raw.txt](raw.txt). Scenarios: `godot/benchmarks/scenarios/battlefield_marks_3d.gd` and
`battlefield_marks_2d.gd` ([benchmarks.md](../../benchmarks.md)). Reproduce:

`godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- --scenario battlefield_marks_3d --warmup 120 --frames 600 --warmup-ms 5000 --measure-ms 10000 --seed 0`

(and the same with `battlefield_marks_2d`).

- Workload: 50 entities are destroyed every second, without pause, for the whole run (about 25,000 deaths per
  run). Each death is one `ENTITY_DESTROYED` on the combat channel; the entity's `DebrisProfile` throws 12
  pieces and leaves one mark. The presenter has its default pools: 24 bursts of 12 pieces (288 pieces) and 64
  marks. A burst lives 5.5 s and a mark 38 s, so after the first second both pools stay full and every death
  reuses the oldest slot: each tick is the worst case. The scenario steps 1/60 s per tick and advances the
  presenter itself.
- Series: `marks_events` is the tick's emits through the channel (the presenter's `on_event`: profile lookup,
  burst start with 12 piece states, mark start, fog check), `marks_advance` one `core.advance(1/60)` (flying
  pieces, fades, ends), `marks_total` both.
- Setup: headless Godot 4.8 .NET, Debug C# build, Linux 7.3.7, 6 vCPUs on the shared build VM (no GPU, no
  display), three runs per scenario. Absolute times are noisy.

| Series (ms per tick, p50 / p95 / p99) | 3D (3 runs) | 2D (3 runs) |
|---|---|---|
| `marks_events` | 0.137 / 0.161 / 0.209, 0.137 / 0.154 / 0.167, 0.137 / 0.156 / 0.173 | 0.126 / 0.140 / 0.154, 0.130 / 0.156 / 0.231, 0.123 / 0.136 / 0.145 |
| `marks_advance` | 0.292 / 0.320 / 0.419, 0.289 / 0.310 / 0.327, 0.293 / 0.317 / 0.339 | 0.366 / 0.390 / 0.415, 0.377 / 0.423 / 0.682, 0.362 / 0.385 / 0.403 |
| `marks_total` | 0.426 / 0.477 / 0.589, 0.425 / 0.458 / 0.482, 0.430 / 0.466 / 0.495 | 0.490 / 0.523 / 0.551, 0.506 / 0.570 / 0.903, 0.484 / 0.515 / 0.541 |
| presenter nodes before / after | 376 / 376 | 377 / 377 |

Findings:

- At 50 deaths per second the marks cost about 0.43 ms (3D) and 0.49 ms (2D) of CPU per 1/60 s tick at p50,
  under 0.6 ms at p99 except one 2D run (0.90 ms). That is about 2.6 % (3D) and 3 % (2D) of a 16.7 ms frame,
  on a Debug build.
- One death costs about 0.16 ms (0.137 ms for the 0.83 deaths of a tick). The rest is the advance: at this
  rate most of the 24 bursts are still in the air, so up to 288 pieces move each tick. A slower death rate
  costs less, because pieces on the ground and marks before their fade are skipped.
- The node count does not grow: every node is made when the pools are built (also asserted, with
  `Performance.OBJECT_COUNT`, in `test_battlefield_marks.gd`).
- **GPU time was not measured.** Headless Godot renders nothing on this VM. On the GPU, 3D draws up to
  288 `MeshInstance3D` boxes and 64 decals, and 2D draws up to 352 sprites. Run the command above without
  `--headless` on the [reference hardware](../reference-hardware.md) to see the frame time.

## Screenshots

The combat demo, 1.5 s after the red target is destroyed, rendered with the Vulkan Forward+ renderer on
llvmpipe under Xvfb (`--fixed-fps 30`, so both runs stop at the same frame). Before: the same scene with the
`marks` export off. After: red chunks lie around the target and a crater marks where it stood.

| | Before (`marks` off) | After (`marks` on) |
|---|---|---|
| 2D | ![2D before](combat_2d_before.png) | ![2D after](combat_2d_after.png) |
| 3D | ![3D before](combat_3d_before.png) | ![3D after](combat_3d_after.png) |
