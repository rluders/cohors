# Benchmark: reference_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 3 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `unknown` |
| Created (UTC) | 2026-12-16T18:16:48Z |
| Memory static / peak | 98.88 MiB / 98.93 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 1.208 | 20.455 | 22.370 | 4169 |
| Simulation tick | 12.750 | 15.396 | 16.262 | 1800 |
| System: movement | 1.890 | 2.281 | 2.512 | 1800 |
| System: navigation_and_physics | 10.784 | 13.498 | 14.133 | 1800 |
