# Benchmark: simulation_tick

| Field | Value |
|---|---|
| Status | ok |
| Dimension | none |
| Units | 10000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 10 / 120 × 2 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `019bd5810a5ab460ece95f2d2997e39e2b0ba744` |
| Created (UTC) | 2026-12-17T06:29:50Z |
| Memory static / peak | 77.71 MiB / 83.96 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 109.615 | 127.231 | 134.975 | 240 |
| Simulation tick | 109.849 | 127.094 | 134.828 | 240 |
| System: commands_n01000 | 0.003 | 0.003 | 0.004 | 240 |
| System: navigation_intent_n01000 | 3.644 | 7.598 | 8.299 | 240 |
| System: steering_n01000 | 1.497 | 1.639 | 2.360 | 240 |
| System: movement_n01000 | 0.466 | 0.494 | 0.694 | 240 |
| System: post_step_n01000 | 0.124 | 0.156 | 0.249 | 240 |
| System: snapshot_n01000 | 0.126 | 0.140 | 0.210 | 240 |
| System: total_n01000 | 5.803 | 9.595 | 10.437 | 240 |
| System: commands_n02000 | 0.003 | 0.004 | 0.006 | 240 |
| System: navigation_intent_n02000 | 7.795 | 12.030 | 13.418 | 240 |
| System: steering_n02000 | 2.849 | 3.156 | 3.954 | 240 |
| System: movement_n02000 | 0.930 | 0.976 | 1.030 | 240 |
| System: post_step_n02000 | 0.264 | 0.331 | 0.375 | 240 |
| System: snapshot_n02000 | 0.255 | 0.271 | 0.412 | 240 |
| System: total_n02000 | 11.979 | 16.272 | 17.218 | 240 |
| System: commands_n05000 | 0.007 | 0.007 | 0.008 | 240 |
| System: navigation_intent_n05000 | 16.630 | 20.527 | 21.880 | 240 |
| System: steering_n05000 | 7.289 | 8.211 | 10.179 | 240 |
| System: movement_n05000 | 2.327 | 2.418 | 2.877 | 240 |
| System: post_step_n05000 | 0.797 | 0.892 | 1.174 | 240 |
| System: snapshot_n05000 | 0.623 | 0.657 | 0.969 | 240 |
| System: total_n05000 | 27.419 | 32.169 | 33.592 | 240 |
| System: commands_n10000 | 0.012 | 0.017 | 0.023 | 240 |
| System: navigation_intent_n10000 | 33.175 | 44.772 | 46.696 | 240 |
| System: steering_n10000 | 24.041 | 27.810 | 28.918 | 240 |
| System: movement_n10000 | 4.642 | 5.142 | 5.755 | 240 |
| System: post_step_n10000 | 1.680 | 1.786 | 2.263 | 240 |
| System: snapshot_n10000 | 1.244 | 1.314 | 1.774 | 240 |
| System: total_n10000 | 63.296 | 76.033 | 80.941 | 240 |
