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
| Created (UTC) | 2026-12-15T01:07:03Z |
| Memory static / peak | 137.3 MiB / 137.4 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.440 | 0.816 | 4.337 | 16635 |
| Simulation tick | 3.596 | 4.456 | 4.892 | 600 |
| System: movement | 0.551 | 0.774 | 0.889 | 600 |
| System: navigation_and_physics | 3.028 | 3.737 | 3.996 | 600 |
| System: render_cpu | 0.075 | 0.114 | 0.195 | 16635 |
| System: render_gpu | 0.286 | 0.287 | 0.289 | 16635 |
