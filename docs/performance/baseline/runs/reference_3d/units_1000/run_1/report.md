# Benchmark: reference_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `8da8e349a882462c1c9524738c3e0b0e33e75b59` |
| Created (UTC) | 2026-12-15T01:07:50Z |
| Memory static / peak | 160.6 MiB / 160.8 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.719 | 9.733 | 11.088 | 5566 |
| Simulation tick | 8.895 | 10.544 | 11.437 | 600 |
| System: movement | 1.502 | 1.887 | 2.046 | 600 |
| System: navigation_and_physics | 7.366 | 8.947 | 9.479 | 600 |
| System: render_cpu | 0.192 | 0.461 | 0.542 | 5566 |
| System: render_gpu | 0.520 | 0.523 | 0.525 | 5566 |
