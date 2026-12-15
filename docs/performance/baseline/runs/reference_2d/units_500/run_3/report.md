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
| Created (UTC) | 2026-12-15T00:58:13Z |
| Memory static / peak | 111.9 MiB / 111.9 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.588 | 0.926 | 3.529 | 13807 |
| Simulation tick | 2.615 | 3.268 | 3.586 | 600 |
| System: movement | 0.358 | 0.486 | 0.589 | 600 |
| System: navigation_and_physics | 2.235 | 2.847 | 3.071 | 600 |
| System: render_cpu | 0.161 | 0.209 | 0.254 | 13807 |
| System: render_gpu | 0.121 | 0.122 | 0.122 | 13807 |
