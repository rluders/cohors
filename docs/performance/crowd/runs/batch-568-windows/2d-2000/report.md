# Benchmark: crowd_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 2000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `b24c943336b57edd6ff515737b51e231d71cc6e6` |
| Created (UTC) | 2027-01-02T15:24:25Z |
| Memory static / peak | 125.4 MiB / 161.0 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 2.850 | 3.919 | 9.014 | 2800 |
| Simulation tick | 2.829 | 3.881 | 8.973 | 2800 |
| System: paths | 0.001 | 0.002 | 6.053 | 2800 |
| System: gather | 0.288 | 0.434 | 0.483 | 2800 |
| System: neighbors | 0.000 | 0.000 | 0.000 | 2800 |
| System: steering | 0.627 | 0.893 | 1.094 | 2800 |
| System: integrate | 0.480 | 0.655 | 0.674 | 2800 |
| System: clamp | 0.390 | 0.500 | 0.554 | 2800 |
| System: apply | 0.962 | 1.308 | 1.534 | 2800 |
