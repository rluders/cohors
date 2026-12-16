# Benchmark: crowd_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 3 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `d7a95a246cf2e880848ed4bc43d97de1c357ee62` |
| Created (UTC) | 2026-12-16T18:36:08Z |
| Memory static / peak | 92.52 MiB / 93.82 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 11.485 | 14.966 | 17.990 | 8400 |
| Simulation tick | 11.388 | 14.861 | 17.876 | 8400 |
| System: paths | 0.785 | 1.072 | 7.158 | 8400 |
| System: gather | 2.463 | 3.017 | 3.379 | 8400 |
| System: neighbors | 1.676 | 2.805 | 3.540 | 8400 |
| System: steering | 0.646 | 1.413 | 1.749 | 8400 |
| System: integrate | 0.266 | 0.328 | 0.391 | 8400 |
| System: clamp | 0.924 | 1.165 | 1.344 | 8400 |
| System: apply | 3.945 | 4.807 | 5.225 | 8400 |
