# Benchmark: crowd_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 2000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `b24c943336b57edd6ff515737b51e231d71cc6e6` |
| Created (UTC) | 2027-01-02T15:27:44Z |
| Memory static / peak | 105.8 MiB / 120.7 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 16.235 | 25.311 | 33.259 | 2800 |
| Simulation tick | 16.183 | 25.245 | 33.165 | 2800 |
| System: paths | 0.792 | 1.879 | 7.341 | 2800 |
| System: gather | 3.414 | 5.591 | 7.655 | 2800 |
| System: neighbors | 0.825 | 1.634 | 2.422 | 2800 |
| System: steering | 0.104 | 0.187 | 0.244 | 2800 |
| System: integrate | 0.493 | 0.703 | 0.805 | 2800 |
| System: clamp | 2.397 | 3.748 | 5.220 | 2800 |
| System: apply | 6.569 | 10.611 | 13.973 | 2800 |
