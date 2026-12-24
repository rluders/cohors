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
| Created (UTC) | 2026-12-24T03:47:43Z |
| Memory static / peak | 106.1 MiB / 116.4 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 13.498 | 18.158 | 21.275 | 5600 |
| Simulation tick | 13.460 | 18.064 | 21.170 | 5600 |
| System: paths | 0.699 | 1.236 | 6.674 | 5600 |
| System: gather | 2.836 | 3.829 | 4.707 | 5600 |
| System: neighbors | 0.809 | 1.392 | 2.028 | 5600 |
| System: steering | 0.103 | 0.183 | 0.231 | 5600 |
| System: integrate | 0.479 | 0.569 | 0.673 | 5600 |
| System: clamp | 2.074 | 2.716 | 3.324 | 5600 |
| System: apply | 5.042 | 6.820 | 8.374 | 5600 |
