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
| Created (UTC) | 2026-12-15T01:11:01Z |
| Memory static / peak | 211.7 MiB / 212.5 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 239.607 | 367.718 | 374.847 | 300 |
| Simulation tick | 29.584 | 45.733 | 47.717 | 2400 |
| System: movement | 3.510 | 4.129 | 4.417 | 2400 |
| System: navigation_and_physics | 25.928 | 41.872 | 43.853 | 2400 |
| System: render_cpu | 1.354 | 1.539 | 1.666 | 300 |
| System: render_gpu | 0.988 | 0.991 | 0.994 | 300 |
