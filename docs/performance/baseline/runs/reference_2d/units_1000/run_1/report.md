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
| Created (UTC) | 2026-12-15T00:58:44Z |
| Memory static / peak | 123.4 MiB / 123.5 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.926 | 7.208 | 8.570 | 6499 |
| Simulation tick | 6.397 | 8.000 | 8.452 | 600 |
| System: movement | 0.780 | 1.035 | 1.183 | 600 |
| System: navigation_and_physics | 5.571 | 7.159 | 7.572 | 600 |
| System: render_cpu | 0.307 | 0.409 | 0.575 | 6499 |
| System: render_gpu | 0.227 | 0.227 | 0.228 | 6499 |
