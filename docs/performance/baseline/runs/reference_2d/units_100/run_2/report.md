# Benchmark: reference_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 100 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `03be695a33c7f4042070e81791922d6d69e4e693` |
| Created (UTC) | 2026-12-15T00:56:55Z |
| Memory static / peak | 102.9 MiB / 102.9 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.451 | 0.660 | 1.191 | 20733 |
| Simulation tick | 0.660 | 0.849 | 0.942 | 600 |
| System: movement | 0.089 | 0.129 | 0.161 | 600 |
| System: navigation_and_physics | 0.561 | 0.737 | 0.828 | 600 |
| System: render_cpu | 0.049 | 0.064 | 0.080 | 20733 |
| System: render_gpu | 0.035 | 0.036 | 0.036 | 20733 |
