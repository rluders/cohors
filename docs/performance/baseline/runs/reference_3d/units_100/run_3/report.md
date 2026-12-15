# Benchmark: reference_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 100 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `8da8e349a882462c1c9524738c3e0b0e33e75b59` |
| Created (UTC) | 2026-12-15T01:06:16Z |
| Memory static / peak | 121.1 MiB / 121.1 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.452 | 0.647 | 1.626 | 20482 |
| Simulation tick | 1.062 | 1.304 | 1.404 | 600 |
| System: movement | 0.141 | 0.207 | 0.239 | 600 |
| System: navigation_and_physics | 0.912 | 1.114 | 1.218 | 600 |
| System: render_cpu | 0.052 | 0.074 | 0.091 | 20482 |
| System: render_gpu | 0.095 | 0.098 | 0.099 | 20482 |
