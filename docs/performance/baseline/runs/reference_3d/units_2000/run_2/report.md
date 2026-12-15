# Benchmark: reference_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 2000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `8da8e349a882462c1c9524738c3e0b0e33e75b59` |
| Created (UTC) | 2026-12-15T01:12:22Z |
| Memory static / peak | 211.8 MiB / 212.2 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 238.213 | 355.733 | 375.577 | 300 |
| Simulation tick | 29.577 | 44.009 | 47.358 | 2400 |
| System: movement | 3.469 | 4.121 | 4.459 | 2400 |
| System: navigation_and_physics | 26.018 | 40.210 | 43.538 | 2400 |
| System: render_cpu | 1.390 | 1.643 | 1.744 | 300 |
| System: render_gpu | 0.989 | 0.991 | 0.993 | 300 |
