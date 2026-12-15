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
| Created (UTC) | 2026-12-15T01:06:47Z |
| Memory static / peak | 137.3 MiB / 137.4 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.457 | 0.920 | 4.868 | 15370 |
| Simulation tick | 4.053 | 4.862 | 5.217 | 600 |
| System: movement | 0.668 | 0.897 | 0.990 | 600 |
| System: navigation_and_physics | 3.364 | 4.086 | 4.418 | 600 |
| System: render_cpu | 0.079 | 0.130 | 0.214 | 15370 |
| System: render_gpu | 0.286 | 0.288 | 0.289 | 15370 |
