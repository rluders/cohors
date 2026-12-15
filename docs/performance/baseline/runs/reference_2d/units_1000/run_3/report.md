# Benchmark: reference_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 120 / 300 × 1 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `03be695a33c7f4042070e81791922d6d69e4e693` |
| Created (UTC) | 2026-12-15T00:59:15Z |
| Memory static / peak | 123.4 MiB / 123.5 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 0.945 | 7.245 | 9.203 | 6301 |
| Simulation tick | 6.377 | 8.586 | 9.239 | 600 |
| System: movement | 0.792 | 1.091 | 1.185 | 600 |
| System: navigation_and_physics | 5.532 | 7.616 | 8.144 | 600 |
| System: render_cpu | 0.318 | 0.460 | 0.620 | 6301 |
| System: render_gpu | 0.226 | 0.227 | 0.227 | 6301 |
