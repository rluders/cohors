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
| Created (UTC) | 2026-12-15T01:05:05Z |
| Memory static / peak | 121.4 MiB / 121.5 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.450 | 0.669 | 1.653 | 20450 |
| Simulation tick | 1.069 | 1.448 | 1.898 | 600 |
| System: movement | 0.142 | 0.242 | 0.323 | 600 |
| System: navigation_and_physics | 0.921 | 1.223 | 1.606 | 600 |
| System: render_cpu | 0.052 | 0.077 | 0.097 | 20450 |
| System: render_gpu | 0.095 | 0.098 | 0.100 | 20450 |
