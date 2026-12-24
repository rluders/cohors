# Benchmark: crowd_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 2000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 2 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `dc9ba35bd27e99dd32d8c9c5b655f1ac40e6c8d4` |
| Created (UTC) | 2026-12-24T03:45:12Z |
| Memory static / peak | 107.5 MiB / 117.7 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 11.644 | 14.921 | 17.402 | 5600 |
| Simulation tick | 11.610 | 14.856 | 17.319 | 5600 |
| System: paths | 0.673 | 0.937 | 6.196 | 5600 |
| System: gather | 2.766 | 3.419 | 4.125 | 5600 |
| System: neighbors | 0.800 | 1.345 | 2.247 | 5600 |
| System: steering | 0.102 | 0.168 | 0.216 | 5600 |
| System: integrate | 0.495 | 0.558 | 0.656 | 5600 |
| System: clamp | 1.112 | 1.267 | 1.545 | 5600 |
| System: apply | 4.249 | 5.514 | 6.478 | 5600 |
