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
| Created (UTC) | 2027-01-02T15:24:15Z |
| Memory static / peak | 126.0 MiB / 159.3 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 3.006 | 3.976 | 9.581 | 2800 |
| Simulation tick | 2.985 | 3.948 | 9.558 | 2800 |
| System: paths | 0.001 | 0.002 | 6.699 | 2800 |
| System: gather | 0.200 | 0.311 | 0.368 | 2800 |
| System: neighbors | 0.000 | 0.000 | 0.000 | 2800 |
| System: steering | 0.620 | 0.890 | 1.162 | 2800 |
| System: integrate | 0.507 | 0.634 | 0.659 | 2800 |
| System: clamp | 0.420 | 0.508 | 0.560 | 2800 |
| System: apply | 1.198 | 1.508 | 1.756 | 2800 |
