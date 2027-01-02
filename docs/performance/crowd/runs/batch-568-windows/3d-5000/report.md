# Benchmark: crowd_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 5000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `b24c943336b57edd6ff515737b51e231d71cc6e6` |
| Created (UTC) | 2027-01-02T15:24:50Z |
| Memory static / peak | 161.2 MiB / 190.1 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 7.816 | 12.175 | 14.966 | 2800 |
| Simulation tick | 7.781 | 12.113 | 14.926 | 2800 |
| System: paths | 0.002 | 5.182 | 7.874 | 2800 |
| System: gather | 0.616 | 1.109 | 1.595 | 2800 |
| System: neighbors | 0.000 | 0.000 | 0.000 | 2800 |
| System: steering | 1.581 | 2.505 | 2.984 | 2800 |
| System: integrate | 1.165 | 1.571 | 1.637 | 2800 |
| System: clamp | 1.066 | 1.306 | 1.392 | 2800 |
| System: apply | 3.049 | 4.123 | 4.970 | 2800 |
