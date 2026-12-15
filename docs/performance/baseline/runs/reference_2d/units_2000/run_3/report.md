# Benchmark: reference_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 2000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `03be695a33c7f4042070e81791922d6d69e4e693` |
| Created (UTC) | 2026-12-15T01:00:21Z |
| Memory static / peak | 149.0 MiB / 149.1 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 18.722 | 178.899 | 191.673 | 300 |
| Simulation tick | 17.168 | 23.761 | 24.958 | 712 |
| System: movement | 1.697 | 2.200 | 2.415 | 712 |
| System: navigation_and_physics | 15.591 | 21.793 | 23.234 | 712 |
| System: render_cpu | 1.150 | 1.385 | 1.478 | 300 |
| System: render_gpu | 0.454 | 0.455 | 0.456 | 300 |
