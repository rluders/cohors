# Benchmark: crowd_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 10000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `b24c943336b57edd6ff515737b51e231d71cc6e6` |
| Created (UTC) | 2027-01-02T15:26:55Z |
| Memory static / peak | 187.4 MiB / 241.2 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 17.040 | 23.040 | 26.242 | 2800 |
| Simulation tick | 16.989 | 22.980 | 26.168 | 2800 |
| System: paths | 0.002 | 5.890 | 8.120 | 2800 |
| System: gather | 2.084 | 3.391 | 4.249 | 2800 |
| System: neighbors | 0.000 | 0.000 | 0.000 | 2800 |
| System: steering | 3.525 | 5.329 | 6.346 | 2800 |
| System: integrate | 2.499 | 3.118 | 3.324 | 2800 |
| System: clamp | 1.872 | 2.487 | 2.738 | 2800 |
| System: apply | 5.833 | 8.455 | 10.290 | 2800 |
