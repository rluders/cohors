# Benchmark: crowd_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `b24c943336b57edd6ff515737b51e231d71cc6e6` |
| Created (UTC) | 2027-01-02T15:24:00Z |
| Memory static / peak | 107.9 MiB / 135.1 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 1.491 | 2.057 | 6.162 | 2800 |
| Simulation tick | 1.475 | 2.029 | 6.130 | 2800 |
| System: paths | 0.001 | 0.002 | 4.291 | 2800 |
| System: gather | 0.094 | 0.153 | 0.179 | 2800 |
| System: neighbors | 0.000 | 0.000 | 0.000 | 2800 |
| System: steering | 0.299 | 0.464 | 0.601 | 2800 |
| System: integrate | 0.224 | 0.308 | 0.322 | 2800 |
| System: clamp | 0.220 | 0.277 | 0.301 | 2800 |
| System: apply | 0.600 | 0.802 | 0.912 | 2800 |
