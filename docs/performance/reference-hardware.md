# Reference hardware (M0.5-03)

The approved budgets in [plan/10](../planning/plan/10-performance-budgets.md) and the
[M0.5 baseline](baseline/README.md) are measured on this one machine, recorded on 2026-12-14. Numbers
from other machines, CI runners included, are not compared against the budgets in absolute terms
without a note.

| Item | Value |
|---|---|
| CPU | AMD Ryzen 9 5900X, 12 cores / 24 threads |
| CPU frequency control | `amd-pstate-epp`, governor `powersave`, EPP `balance_performance` |
| Power profile | `balanced` (power-profiles-daemon) |
| GPU | AMD Radeon RX 7900 XTX (Navi 31) |
| Graphics driver | Mesa 25.3.6 RADV (`mesa-vulkan-drivers-25.3.6-3.fc43`), Vulkan 1.4.328 |
| RAM | 64 GB (62.7 GiB usable) |
| Storage | Samsung SSD 990 PRO 1 TB NVMe, LUKS-encrypted; the repository lives here |
| OS | Fedora Linux 43 Workstation, kernel 7.3.6-100.fc43.x86_64 |
| Desktop | GNOME 49 (mutter 49.8), Wayland session; Godot runs on XWayland (`X11` display server) |
| Displays | 2 screens; primary reported to XWayland as 6144×3456 at 59.97 Hz |
| Benchmark window | 1280×720 windowed, vsync off, `max_fps` 0 (uncapped), always visible |
| Engine | Godot 4.8-stable .NET, official build `6b1d9928daae3867beddb1110a99468b4b09cf34` |
| .NET SDK | 10.0.115 (system) |

## Measurement method

1. Close the Godot editor and other heavy load. Use the `balanced` profile.
2. From the repository root, with `godot` on PATH being Godot 4.8-stable .NET (or `GODOT=/path/...`):

   ```sh
   FRESH=1 tools/benchmarks/run-baseline.sh
   ```

   This runs `reference_2d` and `reference_3d` at 100, 500, 1,000, and 2,000 units. Each scale gets
   one warm-up run, which is discarded, and three measured runs. Every run is a fresh process with a
   1280×720 window, seed 1, at least 5 s and 120 frames of warm-up, and at least 10 s and 300
   measured frames.
3. Keep each benchmark window visible. The harness fails a run when the compositor stops presenting
   the window (a frame of 900 ms or more); re-running the script resumes.
4. Outputs: `docs/performance/baseline/report.{json,md}` and `runs/`. The attribution of each timing
   series is in [docs/benchmarks.md](../benchmarks.md#baseline-m05-02).

A single scenario run:

```sh
godot --path godot --resolution 1280x720 --windowed --script res://benchmarks/benchmark_runner.gd -- \
  --scenario reference_3d --units 1000 --seed 1 --warmup 120 --frames 300 \
  --warmup-ms 5000 --measure-ms 10000 --out /tmp/reference_3d_1000
```
