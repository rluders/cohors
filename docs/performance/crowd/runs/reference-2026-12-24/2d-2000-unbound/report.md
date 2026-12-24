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
| Created (UTC) | 2026-12-24T03:44:06Z |
| Memory static / peak | 107.2 MiB / 117.5 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 11.812 | 16.079 | 21.530 | 5600 |
| Simulation tick | 11.772 | 16.008 | 21.417 | 5600 |
| System: paths | 0.673 | 1.278 | 6.215 | 5600 |
| System: gather | 2.703 | 3.836 | 5.320 | 5600 |
| System: neighbors | 0.843 | 1.411 | 2.064 | 5600 |
| System: steering | 0.104 | 0.179 | 0.240 | 5600 |
| System: integrate | 0.492 | 0.638 | 0.820 | 5600 |
| System: clamp | 1.153 | 1.456 | 1.968 | 5600 |
| System: apply | 4.329 | 5.903 | 8.382 | 5600 |
