# Benchmark: reference_3d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 3d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 3 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `unknown` |
| Created (UTC) | 2026-12-16T18:17:34Z |
| Memory static / peak | 127.4 MiB / 127.5 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 14.522 | 69.657 | 151.356 | 1766 |
| Simulation tick | 15.330 | 19.057 | 19.884 | 1733 |
| System: movement | 2.715 | 2.987 | 3.346 | 1733 |
| System: navigation_and_physics | 12.593 | 16.258 | 16.777 | 1733 |
