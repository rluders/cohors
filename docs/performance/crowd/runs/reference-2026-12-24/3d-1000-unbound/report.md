# Benchmark: crowd_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 2 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `dc9ba35bd27e99dd32d8c9c5b655f1ac40e6c8d4` |
| Created (UTC) | 2026-12-24T03:45:49Z |
| Memory static / peak | 98.28 MiB / 107.8 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 6.535 | 7.341 | 9.952 | 5600 |
| Simulation tick | 6.510 | 7.301 | 9.921 | 5600 |
| System: paths | 0.342 | 0.387 | 4.250 | 5600 |
| System: gather | 1.359 | 1.456 | 1.692 | 5600 |
| System: neighbors | 0.385 | 0.625 | 0.733 | 5600 |
| System: steering | 0.054 | 0.087 | 0.109 | 5600 |
| System: integrate | 0.239 | 0.264 | 0.306 | 5600 |
| System: clamp | 1.048 | 1.122 | 1.320 | 5600 |
| System: apply | 2.425 | 2.653 | 3.047 | 5600 |
