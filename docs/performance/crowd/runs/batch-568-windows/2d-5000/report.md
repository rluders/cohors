# Benchmark: crowd_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 5000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `b24c943336b57edd6ff515737b51e231d71cc6e6` |
| Created (UTC) | 2027-01-02T15:25:14Z |
| Memory static / peak | 159.5 MiB / 194.4 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 7.442 | 11.636 | 15.527 | 2800 |
| Simulation tick | 7.412 | 11.579 | 15.470 | 2800 |
| System: paths | 0.002 | 4.614 | 7.476 | 2800 |
| System: gather | 0.762 | 1.236 | 1.618 | 2800 |
| System: neighbors | 0.000 | 0.000 | 0.000 | 2800 |
| System: steering | 1.563 | 2.379 | 2.790 | 2800 |
| System: integrate | 1.212 | 1.599 | 1.674 | 2800 |
| System: clamp | 1.007 | 1.281 | 1.419 | 2800 |
| System: apply | 2.489 | 3.624 | 4.525 | 2800 |
