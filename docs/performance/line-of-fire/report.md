# Direct-fire line of fire cost (M8-08)

Raw output: [raw.txt](raw.txt). Reproduce:
`COHORS_LOF_BENCH=1 COHORS_LOF_BENCH_OUT=docs/performance/line-of-fire/raw.txt GODOT=/usr/local/bin/godot dotnet test godot/RTSFramework.csproj --settings godot/.runsettings --filter "FullyQualifiedName~LineOfFireBenchmarkTest"`
(`godot/tests/csharp/LineOfFireBenchmarkTest.cs`).

- Setup: .NET 10, Debug build (the test project config), Linux 7.3.7, 6 vCPUs on a shared VM, so absolute times are noisy.
  No baseline or target exists for this query and none is claimed.
- Geometry: 256x256 cells of 1 unit, chunk size 16; about 5% of cells (3,276 draws, so slightly fewer distinct cells) are
  occluders with tops in [1, 3), committed once. Snapshot generation 2 (the initial snapshot is 1, one commit publishes the walls).
- Queries: 100, 500 and 1,000 segments per batch, 5-30 cells long, random direction, both endpoints at height 1, default policy
  (endpoint cells ignored). Fixed RNG seed, so the batch is the same on every run; 48%, 55% and 59% of them are blocked.
- One `LineOfFire.QueryBatch` call per sample; 500 timed batches after 20 warm-up. Percentiles are over 500 samples.
  Allocations are `GC.GetAllocatedBytesForCurrentThread` divided by batches.

| pairs | p50 | p95 | p99 | alloc per batch | per pair (p50) |
|---|---|---|---|---|---|
| 100 | 0.244 ms | 0.279 ms | 0.364 ms | 40 B | 2.4 us |
| 500 | 1.276 ms | 1.452 ms | 2.066 ms | 40 B | 2.6 us |
| 1,000 | 2.156 ms | 2.680 ms | 4.122 ms | 40 B | 2.2 us |

Findings:

- Cost is linear in pairs, about 2-3 us per pair in a Debug build; the 40 B per batch is the same constant the geometry reads show,
  nothing is allocated per query.
- The whole batch is one managed call over one snapshot, so no engine call or language crossing happens per attacker.
- No budget miss is attributed to this query, so no native promotion is proposed (ADR-026).
