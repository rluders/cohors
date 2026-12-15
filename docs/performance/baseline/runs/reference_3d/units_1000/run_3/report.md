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
| Created (UTC) | 2026-12-15T01:08:21Z |
| Memory static / peak | 160.3 MiB / 160.4 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.702 | 9.463 | 10.837 | 6056 |
| Simulation tick | 8.797 | 10.444 | 10.954 | 600 |
| System: movement | 1.414 | 1.746 | 1.921 | 600 |
| System: navigation_and_physics | 7.339 | 8.825 | 9.324 | 600 |
| System: render_cpu | 0.188 | 0.443 | 0.521 | 6056 |
| System: render_gpu | 0.521 | 0.522 | 0.524 | 6056 |
