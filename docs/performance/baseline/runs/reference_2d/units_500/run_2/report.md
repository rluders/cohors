# Benchmark: reference_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 500 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `03be695a33c7f4042070e81791922d6d69e4e693` |
| Created (UTC) | 2026-12-15T00:57:57Z |
| Memory static / peak | 111.9 MiB / 111.9 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.621 | 1.030 | 3.929 | 12840 |
| Simulation tick | 2.916 | 3.578 | 3.824 | 600 |
| System: movement | 0.401 | 0.579 | 0.716 | 600 |
| System: navigation_and_physics | 2.513 | 3.087 | 3.277 | 600 |
| System: render_cpu | 0.169 | 0.225 | 0.310 | 12840 |
| System: render_gpu | 0.121 | 0.121 | 0.122 | 12840 |
