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
| Created (UTC) | 2026-12-15T01:13:42Z |
| Memory static / peak | 211.2 MiB / 211.8 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 240.356 | 334.339 | 358.600 | 300 |
| Simulation tick | 29.603 | 41.556 | 44.473 | 2400 |
| System: movement | 3.538 | 4.207 | 4.524 | 2400 |
| System: navigation_and_physics | 26.011 | 37.669 | 40.772 | 2400 |
| System: render_cpu | 1.360 | 1.584 | 1.734 | 300 |
| System: render_gpu | 1.034 | 1.038 | 1.040 | 300 |
