# Benchmark: entity_storage

| Field | Value |
|---|---|
| Status | ok |
| Dimension | none |
| Units | 10000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 10 / 120 × 2 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `019bd5810a5ab460ece95f2d2997e39e2b0ba744` |
| Created (UTC) | 2026-12-17T06:10:34Z |
| Memory static / peak | 78.17 MiB / 78.80 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 1.359 | 6.248 | 8.793 | 8853 |
| Simulation tick | 1.275 | 5.045 | 7.192 | 8853 |
| System: integrate_n01000 | 0.079 | 0.190 | 1.203 | 8853 |
| System: integrate_n05000 | 0.388 | 1.681 | 3.251 | 8853 |
| System: integrate_n10000 | 0.780 | 3.619 | 4.985 | 8853 |
