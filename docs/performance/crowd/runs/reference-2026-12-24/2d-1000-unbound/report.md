# Benchmark: crowd_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 2 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `dc9ba35bd27e99dd32d8c9c5b655f1ac40e6c8d4` |
| Created (UTC) | 2026-12-24T03:42:24Z |
| Memory static / peak | 98.70 MiB / 108.4 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 5.606 | 6.892 | 9.341 | 5600 |
| Simulation tick | 5.580 | 6.845 | 9.264 | 5600 |
| System: paths | 0.331 | 0.404 | 4.331 | 5600 |
| System: gather | 1.314 | 1.526 | 1.887 | 5600 |
| System: neighbors | 0.389 | 0.635 | 0.853 | 5600 |
| System: steering | 0.054 | 0.090 | 0.118 | 5600 |
| System: integrate | 0.209 | 0.251 | 0.315 | 5600 |
| System: clamp | 0.582 | 0.646 | 0.768 | 5600 |
| System: apply | 2.026 | 2.461 | 2.997 | 5600 |
