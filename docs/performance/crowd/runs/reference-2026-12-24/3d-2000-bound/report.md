# Benchmark: crowd_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 2000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 2 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `dc9ba35bd27e99dd32d8c9c5b655f1ac40e6c8d4` |
| Created (UTC) | 2026-12-24T03:48:59Z |
| Memory static / peak | 106.4 MiB / 116.0 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 13.520 | 17.179 | 21.459 | 5600 |
| Simulation tick | 13.477 | 17.119 | 21.358 | 5600 |
| System: paths | 0.715 | 1.061 | 7.008 | 5600 |
| System: gather | 2.935 | 3.643 | 5.046 | 5600 |
| System: neighbors | 0.801 | 1.349 | 2.238 | 5600 |
| System: steering | 0.103 | 0.170 | 0.217 | 5600 |
| System: integrate | 0.468 | 0.554 | 0.851 | 5600 |
| System: clamp | 2.058 | 2.498 | 3.276 | 5600 |
| System: apply | 5.022 | 6.175 | 7.503 | 5600 |
