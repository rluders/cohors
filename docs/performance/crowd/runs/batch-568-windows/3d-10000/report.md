# Benchmark: crowd_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 10000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `b24c943336b57edd6ff515737b51e231d71cc6e6` |
| Created (UTC) | 2027-01-02T15:26:04Z |
| Memory static / peak | 189.4 MiB / 233.2 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 17.220 | 22.547 | 25.735 | 2800 |
| Simulation tick | 17.161 | 22.484 | 25.663 | 2800 |
| System: paths | 0.002 | 6.456 | 8.569 | 2800 |
| System: gather | 1.770 | 2.726 | 3.386 | 2800 |
| System: neighbors | 0.000 | 0.000 | 0.000 | 2800 |
| System: steering | 3.471 | 5.179 | 5.929 | 2800 |
| System: integrate | 2.376 | 3.111 | 3.268 | 2800 |
| System: clamp | 1.983 | 2.504 | 2.698 | 2800 |
| System: apply | 6.447 | 8.551 | 10.046 | 2800 |
