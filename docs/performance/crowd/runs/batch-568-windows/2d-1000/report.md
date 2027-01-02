# Benchmark: crowd_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `b24c943336b57edd6ff515737b51e231d71cc6e6` |
| Created (UTC) | 2027-01-02T15:24:05Z |
| Memory static / peak | 107.8 MiB / 135.5 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 1.404 | 1.897 | 5.646 | 2800 |
| Simulation tick | 1.388 | 1.871 | 5.623 | 2800 |
| System: paths | 0.001 | 0.002 | 3.694 | 2800 |
| System: gather | 0.137 | 0.211 | 0.231 | 2800 |
| System: neighbors | 0.000 | 0.000 | 0.000 | 2800 |
| System: steering | 0.301 | 0.445 | 0.556 | 2800 |
| System: integrate | 0.218 | 0.303 | 0.316 | 2800 |
| System: clamp | 0.208 | 0.258 | 0.294 | 2800 |
| System: apply | 0.478 | 0.639 | 0.778 | 2800 |
