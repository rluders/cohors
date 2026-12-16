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
| Created (UTC) | 2026-12-16T18:41:22Z |
| Memory static / peak | 93.03 MiB / 100.7 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 12.158 | 15.355 | 19.484 | 8400 |
| Simulation tick | 12.059 | 15.239 | 19.363 | 8400 |
| System: paths | 0.865 | 1.118 | 8.032 | 8400 |
| System: gather | 2.673 | 3.312 | 3.642 | 8400 |
| System: neighbors | 0.761 | 1.154 | 1.831 | 8400 |
| System: steering | 0.102 | 0.167 | 0.220 | 8400 |
| System: integrate | 0.285 | 0.351 | 0.427 | 8400 |
| System: clamp | 1.903 | 2.411 | 2.679 | 8400 |
| System: apply | 4.699 | 5.757 | 6.302 | 8400 |
