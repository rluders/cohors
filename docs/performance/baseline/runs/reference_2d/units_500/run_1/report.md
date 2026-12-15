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
| Created (UTC) | 2026-12-15T00:57:42Z |
| Memory static / peak | 111.9 MiB / 111.9 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.590 | 0.920 | 3.517 | 13812 |
| Simulation tick | 2.564 | 3.297 | 3.563 | 600 |
| System: movement | 0.373 | 0.506 | 0.603 | 600 |
| System: navigation_and_physics | 2.185 | 2.815 | 3.098 | 600 |
| System: render_cpu | 0.158 | 0.208 | 0.242 | 13812 |
| System: render_gpu | 0.121 | 0.121 | 0.122 | 13812 |
