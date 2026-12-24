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
| Created (UTC) | 2026-12-24T03:46:26Z |
| Memory static / peak | 98.32 MiB / 107.4 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 6.628 | 7.770 | 10.594 | 5600 |
| Simulation tick | 6.603 | 7.733 | 10.551 | 5600 |
| System: paths | 0.336 | 0.399 | 4.987 | 5600 |
| System: gather | 1.415 | 1.577 | 1.863 | 5600 |
| System: neighbors | 0.391 | 0.630 | 0.805 | 5600 |
| System: steering | 0.055 | 0.088 | 0.112 | 5600 |
| System: integrate | 0.276 | 0.306 | 0.361 | 5600 |
| System: clamp | 1.025 | 1.122 | 1.320 | 5600 |
| System: apply | 2.433 | 2.791 | 3.238 | 5600 |
