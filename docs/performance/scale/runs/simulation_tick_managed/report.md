# Benchmark: simulation_tick

| Field | Value |
|---|---|
| Status | ok |
| Dimension | none |
| Units | 10000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 5 / 30 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `019bd5810a5ab460ece95f2d2997e39e2b0ba744` |
| Created (UTC) | 2026-12-17T06:30:15Z |
| Memory static / peak | 76.85 MiB / 78.83 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 696.660 | 816.966 | 869.610 | 30 |
| Simulation tick | 679.565 | 816.818 | 869.244 | 30 |
| System: commands_n01000 | 0.003 | 0.005 | 0.007 | 30 |
| System: navigation_intent_n01000 | 35.347 | 70.842 | 71.658 | 30 |
| System: steering_n01000 | 1.479 | 2.408 | 6.286 | 30 |
| System: movement_n01000 | 0.402 | 0.465 | 0.484 | 30 |
| System: post_step_n01000 | 0.108 | 0.159 | 0.181 | 30 |
| System: snapshot_n01000 | 0.126 | 0.163 | 0.227 | 30 |
| System: total_n01000 | 37.298 | 73.183 | 73.599 | 30 |
| System: commands_n02000 | 0.004 | 0.007 | 0.008 | 30 |
| System: navigation_intent_n02000 | 75.523 | 117.583 | 119.326 | 30 |
| System: steering_n02000 | 2.821 | 3.176 | 3.705 | 30 |
| System: movement_n02000 | 0.603 | 0.721 | 0.728 | 30 |
| System: post_step_n02000 | 0.209 | 0.238 | 0.238 | 30 |
| System: snapshot_n02000 | 0.245 | 0.269 | 0.338 | 30 |
| System: total_n02000 | 79.523 | 121.783 | 123.441 | 30 |
| System: commands_n05000 | 0.007 | 0.009 | 0.020 | 30 |
| System: navigation_intent_n05000 | 169.678 | 204.327 | 207.188 | 30 |
| System: steering_n05000 | 7.512 | 8.027 | 8.366 | 30 |
| System: movement_n05000 | 1.386 | 1.688 | 1.699 | 30 |
| System: post_step_n05000 | 0.564 | 0.690 | 0.832 | 30 |
| System: snapshot_n05000 | 0.614 | 0.662 | 0.724 | 30 |
| System: total_n05000 | 179.658 | 214.698 | 217.217 | 30 |
| System: commands_n10000 | 0.012 | 0.023 | 0.042 | 30 |
| System: navigation_intent_n10000 | 342.599 | 440.406 | 461.544 | 30 |
| System: steering_n10000 | 26.677 | 28.602 | 29.595 | 30 |
| System: movement_n10000 | 3.431 | 4.160 | 4.826 | 30 |
| System: post_step_n10000 | 1.190 | 1.392 | 1.407 | 30 |
| System: snapshot_n10000 | 1.240 | 1.332 | 1.340 | 30 |
| System: total_n10000 | 374.131 | 475.245 | 493.352 | 30 |
