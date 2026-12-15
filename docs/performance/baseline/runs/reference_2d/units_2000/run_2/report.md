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
| Created (UTC) | 2026-12-15T01:00:02Z |
| Memory static / peak | 148.7 MiB / 148.8 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 15.930 | 148.044 | 165.435 | 379 |
| Simulation tick | 15.612 | 20.756 | 22.149 | 562 |
| System: movement | 1.584 | 2.089 | 2.331 | 562 |
| System: navigation_and_physics | 13.999 | 18.979 | 20.317 | 562 |
| System: render_cpu | 1.041 | 1.338 | 1.533 | 379 |
| System: render_gpu | 0.454 | 0.455 | 0.456 | 379 |
