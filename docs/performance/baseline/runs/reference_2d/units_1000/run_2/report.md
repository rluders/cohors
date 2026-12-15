# Benchmark: reference_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `03be695a33c7f4042070e81791922d6d69e4e693` |
| Created (UTC) | 2026-12-15T00:58:59Z |
| Memory static / peak | 123.5 MiB / 123.5 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.918 | 7.208 | 8.712 | 6511 |
| Simulation tick | 6.419 | 8.175 | 8.797 | 600 |
| System: movement | 0.777 | 1.045 | 1.207 | 600 |
| System: navigation_and_physics | 5.624 | 7.343 | 7.775 | 600 |
| System: render_cpu | 0.306 | 0.412 | 0.581 | 6511 |
| System: render_gpu | 0.226 | 0.227 | 0.227 | 6511 |
