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
  pieces, fades, ends), `marks_total` both. A tick has 0 or 1 death (0.83 on average), and the percentiles
  are over all ticks. The manifest's `event_usec_per_death` is the summed `marks_events` time divided by the
  deaths over every tick of the run, warm-up included.
- Setup: headless Godot 4.8 .NET, Debug C# build, Linux 7.3.7, 6 vCPUs on the shared build VM (no GPU, no
  display), three runs per scenario. Absolute times are noisy.

| Series (ms per tick, p50 / p95 / p99) | 3D (3 runs) | 2D (3 runs) |
|---|---|---|
| `marks_events` | 0.147 / 0.170 / 0.193, 0.146 / 0.182 / 0.468, 0.144 / 0.170 / 0.195 | 0.129 / 0.153 / 0.172, 0.134 / 0.153 / 0.181, 0.137 / 0.157 / 0.177 |
| `marks_advance` | 0.309 / 0.339 / 0.365, 0.321 / 0.353 / 0.460, 0.315 / 0.346 / 0.378 | 0.370 / 0.407 / 0.442, 0.377 / 0.405 / 0.455, 0.380 / 0.409 / 0.440 |
| `marks_total` | 0.458 / 0.497 / 0.536, 0.465 / 0.531 / 0.856, 0.459 / 0.501 / 0.553 | 0.498 / 0.549 / 0.598, 0.512 / 0.543 / 0.612, 0.517 / 0.552 / 0.598 |
| `event_usec_per_death` (mean, µs) | 152.7, 159.0, 149.8 | 134.2, 138.6, 140.7 |
| presenter nodes before / after | 376 / 376 | 377 / 377 |

Findings:

- At 50 deaths per second the marks cost about 0.46 ms (3D) and 0.51 ms (2D) of CPU per 1/60 s tick at p50,
  under 0.62 ms at p99 except one 3D run (0.86 ms). That is about 2.8 % (3D) and 3.1 % (2D) of a 16.7 ms
  frame, on a Debug build.
- One death costs about 0.15 ms (3D) and 0.14 ms (2D) on average (`event_usec_per_death`). The rest is the
  advance: at this rate most of the 24 bursts are still in the air, so up to 288 pieces move each tick. A
  slower death rate costs less, because pieces on the ground and marks before their fade are skipped.
- These numbers are from the change after review: per-team mark history, a check of the observing team
  per frame, pieces that shrink while they fade, and an optional start area (`spread`, `start_height`, both 0
  here). They read about 0.03 ms per tick higher than the first runs (0.43 / 0.49 ms), within the noise
  of this VM.
- The node count does not grow: every node is made when the pools are built (also asserted, with
  `Performance.OBJECT_COUNT`, in `test_battlefield_marks.gd`).
- **GPU time was not measured.** Headless Godot renders nothing on this VM. On the GPU, 3D draws up to
  288 `MeshInstance3D` boxes and 64 decals, and 2D draws up to 352 sprites. Run the command above without
  `--headless` on the [reference hardware](../reference-hardware.md) to see the frame time.

## Screenshots

The combat demo, 1.5 s after the red target is destroyed, rendered with the Vulkan Forward+ renderer on
llvmpipe under Xvfb (`--fixed-fps 30`, so both runs stop at the same frame). Before: the same scene with the
`marks` export off. After: red chunks, thrown from the target's whole footprint and height (`spread` 1,
`start_height` 1.5), lie around it and a crater marks where it stood.

| | Before (`marks` off) | After (`marks` on) |
|---|---|---|
| 2D | ![2D before](combat_2d_before.png) | ![2D after](combat_2d_after.png) |
| 3D | ![3D before](combat_3d_before.png) | ![3D after](combat_3d_after.png) |
