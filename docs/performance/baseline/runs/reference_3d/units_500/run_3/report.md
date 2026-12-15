# Benchmark: reference_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 500 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `8da8e349a882462c1c9524738c3e0b0e33e75b59` |
| Created (UTC) | 2026-12-15T01:07:19Z |
| Memory static / peak | 137.3 MiB / 137.4 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.441 | 0.816 | 4.430 | 16522 |
| Simulation tick | 3.697 | 4.485 | 4.839 | 600 |
| System: movement | 0.568 | 0.794 | 0.908 | 600 |
| System: navigation_and_physics | 3.105 | 3.728 | 4.155 | 600 |
| System: render_cpu | 0.075 | 0.113 | 0.196 | 16522 |
| System: render_gpu | 0.286 | 0.287 | 0.289 | 16522 |
