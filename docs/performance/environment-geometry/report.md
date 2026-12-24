# Environment geometry cost (M8-10)

Raw output: [raw.txt](raw.txt). Reproduce:
`COHORS_ENV_BENCH=1 COHORS_ENV_BENCH_OUT=docs/performance/environment-geometry/raw.txt GODOT=/usr/local/bin/godot dotnet test godot/Cohors.csproj --settings godot/.runsettings --filter "FullyQualifiedName~EnvironmentGeometryBenchmarkTest"`
(`godot/tests/csharp/EnvironmentGeometryBenchmarkTest.cs`).

- Setup: .NET 10, Debug build (the test project config), Linux 7.3.7, 6 vCPUs on a shared VM, so absolute times are noisy.
  No baseline exists for this module and none is claimed; no target was set.
- Grids: 64x64, 256x256 and 1024x1024 cells, chunk size 16 (16, 256 and 4096 chunks), flat, no obstacles.
- `commit`: `EnvironmentGeometryPublisher.Commit()` after staging one occlusion edit (a height unique to the iteration, so never a
  no-op) in each of N distinct chunks; N = 0 is the no-op commit. 200 timed commits after 20 warm-up, one stopwatch sample each.
  The staging calls are outside the timed region.
- `read_rect` / `read_plane_points`: one batch of 1,024 or 16,384 cells from one snapshot; 500 timed batches after 20 warm-up.
- Allocations: `GC.GetAllocatedBytesForCurrentThread` divided by iterations (for `commit` this includes the staging calls).
  Percentiles are over 200 or 500 samples.

| grid | commit, 0 changed chunks (p50 / p95 / p99, alloc) | 1 changed chunk | 4 changed chunks |
|---|---|---|---|
| 64x64 | 0.0013 / 0.0014 / 0.0048 ms, 192 B | 0.082 / 0.121 / 0.138 ms, 3.5 KB | 0.329 / 0.395 / 0.458 ms, 13.3 KB |
| 256x256 | 0.019 / 0.024 / 0.032 ms, 2.1 KB | 0.090 / 0.100 / 0.149 ms, 5.4 KB | 0.314 / 0.324 / 0.345 ms, 15.2 KB |
| 1024x1024 | 0.385 / 0.620 / 0.980 ms, 32.8 KB | 0.471 / 0.513 / 1.073 ms, 36.1 KB | 0.673 / 0.768 / 1.325 ms, 45.9 KB |

Batch reads (all grids allocate 40 B per batch):

| grid | read_rect 1,024 cells | read_rect 16,384 | read_plane_points 1,024 | read_plane_points 16,384 |
|---|---|---|---|---|
| 64x64 | 0.086 / 0.099 / 0.123 ms | 0.72 / 1.05 / 1.15 ms | 0.104 / 0.115 / 0.136 ms | 1.77 / 1.97 / 2.88 ms |
| 256x256 | 0.086 / 0.100 / 0.122 ms | 1.34 / 1.42 / 1.46 ms | 0.123 / 0.133 / 0.141 ms | 1.92 / 2.12 / 2.49 ms |
| 1024x1024 | 0.083 / 0.090 / 0.100 ms | 1.36 / 1.48 / 1.81 ms | 0.153 / 0.173 / 0.201 ms | 3.97 / 4.74 / 5.97 ms |

Findings:

- A commit that changes k chunks rebuilds k chunks (about 0.08 ms per 16x16 chunk) and shares the rest; the cost that grows with
  grid size is the per-commit scan and copy of the chunk table (a no-op commit at 1024x1024 is about 0.4 ms and 33 KB, the
  array of 4,096 chunk references plus revision checks, even when nothing changed).
- Batch reads allocate nothing per cell. A rect read costs about 80 ns per cell and a
  plane-point read 100-250 ns per cell in a Debug build; the plane-point cost rises on the larger grid, likely cache misses.
- The no-op commit allocates a chunk array per call even when nothing changes; avoiding that is a possible later optimisation,
  not done here. No native promotion is proposed (ADR-026).
