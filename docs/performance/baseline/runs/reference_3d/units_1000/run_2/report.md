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
| Created (UTC) | 2026-12-15T01:08:05Z |
| Memory static / peak | 160.3 MiB / 160.4 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.698 | 9.537 | 10.861 | 6010 |
| Simulation tick | 8.813 | 10.573 | 11.056 | 600 |
| System: movement | 1.438 | 1.834 | 2.008 | 600 |
| System: navigation_and_physics | 7.332 | 8.993 | 9.482 | 600 |
| System: render_cpu | 0.186 | 0.442 | 0.512 | 6010 |
| System: render_gpu | 0.521 | 0.522 | 0.524 | 6010 |
