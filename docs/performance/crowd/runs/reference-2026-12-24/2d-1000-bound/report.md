# Benchmark: crowd_2d

| Field | Value |
|---|---|
| Status | ok |
| Dimension | 2d |
| Units | 1000 |
| Seed | 1 |
| Warm-up / measured frames × runs | 30 / 2800 × 2 |
| Engine | 4.8-stable (official).mono (6b1d9928daae3867beddb1110a99468b4b09cf34) |
| Commit | `dc9ba35bd27e99dd32d8c9c5b655f1ac40e6c8d4` |
| Created (UTC) | 2026-12-24T03:42:57Z |
| Memory static / peak | 98.75 MiB / 108.0 MiB |

Frame and simulation tick timings are measured separately and never summed.

| Timing (ms) | p50 | p95 | p99 | samples |
|---|---:|---:|---:|---:|
| Frame | 5.711 | 6.815 | 9.273 | 5600 |
| Simulation tick | 5.686 | 6.774 | 9.226 | 5600 |
| System: paths | 0.331 | 0.405 | 3.823 | 5600 |
| System: gather | 1.372 | 1.568 | 1.888 | 5600 |
| System: neighbors | 0.389 | 0.626 | 0.801 | 5600 |
| System: steering | 0.055 | 0.087 | 0.112 | 5600 |
| System: integrate | 0.267 | 0.307 | 0.362 | 5600 |
| System: clamp | 0.564 | 0.634 | 0.764 | 5600 |
| System: apply | 2.020 | 2.416 | 2.866 | 5600 |
