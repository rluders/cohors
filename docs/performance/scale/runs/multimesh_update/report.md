# Benchmark: multimesh_update

| Field | Value |
|---|---|
| Status | ok |
| Dimension | none |
| Units | 10000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 10 / 120 × 2 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `019bd5810a5ab460ece95f2d2997e39e2b0ba744` |
| Created (UTC) | 2026-12-17T06:29:21Z |
| Memory static / peak | 83.47 MiB / 84.50 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 3.740 | 4.275 | 4.509 | 240 |
| Simulation tick | 3.642 | 4.169 | 4.416 | 240 |
| System: snapshot_write_n01000 | 0.028 | 0.043 | 0.051 | 240 |
| System: multimesh_update_3d_n01000 | 0.073 | 0.089 | 0.094 | 240 |
| System: multimesh_update_2d_n01000 | 0.063 | 0.078 | 0.085 | 240 |
| System: snapshot_write_n05000 | 0.085 | 0.103 | 0.118 | 240 |
| System: multimesh_update_3d_n05000 | 0.376 | 0.729 | 0.864 | 240 |
| System: multimesh_update_2d_n05000 | 0.342 | 0.738 | 0.815 | 240 |
| System: snapshot_write_n10000 | 0.167 | 0.186 | 0.277 | 240 |
| System: multimesh_update_3d_n10000 | 0.760 | 1.170 | 1.340 | 240 |
| System: multimesh_update_2d_n10000 | 0.707 | 1.265 | 1.338 | 240 |
