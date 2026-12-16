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
| Created (UTC) | 2026-12-16T18:37:38Z |
| Memory static / peak | 93.60 MiB / 101.3 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 10.580 | 12.606 | 16.807 | 8400 |
| Simulation tick | 10.480 | 12.491 | 16.698 | 8400 |
| System: paths | 0.866 | 1.043 | 7.144 | 8400 |
| System: gather | 2.618 | 3.067 | 3.365 | 8400 |
| System: neighbors | 0.763 | 1.149 | 1.826 | 8400 |
| System: steering | 0.102 | 0.166 | 0.189 | 8400 |
| System: integrate | 0.295 | 0.323 | 0.364 | 8400 |
| System: clamp | 0.966 | 1.170 | 1.357 | 8400 |
| System: apply | 4.155 | 4.912 | 5.195 | 8400 |
