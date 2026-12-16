# Benchmark: crowd_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 3 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `d7a95a246cf2e880848ed4bc43d97de1c357ee62` |
| Created (UTC) | 2026-12-16T18:39:39Z |
| Memory static / peak | 91.99 MiB / 93.48 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 13.914 | 18.397 | 22.349 | 8400 |
| Simulation tick | 13.808 | 18.286 | 22.246 | 8400 |
| System: paths | 0.883 | 1.211 | 8.206 | 8400 |
| System: gather | 2.708 | 3.305 | 3.998 | 8400 |
| System: neighbors | 1.828 | 3.058 | 3.849 | 8400 |
| System: steering | 0.689 | 1.569 | 1.770 | 8400 |
| System: integrate | 0.290 | 0.345 | 0.481 | 8400 |
| System: clamp | 2.001 | 2.488 | 2.861 | 8400 |
| System: apply | 4.662 | 5.620 | 6.479 | 8400 |
