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
| Created (UTC) | 2026-12-15T00:59:46Z |
| Memory static / peak | 148.7 MiB / 148.8 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 15.726 | 141.640 | 163.950 | 390 |
| Simulation tick | 15.771 | 20.277 | 21.717 | 567 |
| System: movement | 1.610 | 2.075 | 2.328 | 567 |
| System: navigation_and_physics | 14.049 | 18.530 | 19.804 | 567 |
| System: render_cpu | 1.056 | 1.310 | 1.398 | 390 |
| System: render_gpu | 0.438 | 0.439 | 0.443 | 390 |
