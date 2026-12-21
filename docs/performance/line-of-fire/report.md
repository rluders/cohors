# Direct-fire line of fire cost (M8-08)

Raw output: [raw.txt](raw.txt). Reproduce:
`COHORS_LOF_BENCH=1 COHORS_LOF_BENCH_OUT=docs/performance/line-of-fire/raw.txt GODOT=/usr/local/bin/godot dotnet test godot/RTSFramework.csproj --settings godot/.runsettings --filter "FullyQualifiedName~LineOfFireBenchmarkTest"`
(`godot/tests/csharp/LineOfFireBenchmarkTest.cs`).

- Setup: .NET 10, Debug build (the test project config), Linux 7.3.7, 6 vCPUs on a shared VM, so absolute times are noisy.
  No baseline or target exists for this query and none is claimed.
- Geometry: 256x256 cells of 1 unit, chunk size 16; about 5% of cells (3,276 draws, so slightly fewer distinct cells) are
  occluders with tops in [1, 3), committed once. Snapshot generation 2 (the initial snapshot is 1, one commit publishes the walls).
- `random` queries: 100, 500 and 1,000 segments per batch, 5-30 cells long, random direction, both endpoints at height 1, default
  policy (endpoint cells ignored). `diagonal` queries: exact 45-degree segments between cell centres, 5-29 cells long, so every
  step is an exact corner tie and the corner path (both side cells) is exercised. Fixed RNG seed, so each batch is the same on every run.
- One `LineOfFire.QueryBatch` call per sample; 500 timed batches after 20 warm-up. Percentiles are over 500 samples.
  Allocations are `GC.GetAllocatedBytesForCurrentThread` divided by batches; the 40 B is the `Stopwatch` object the harness
  creates per sample. `LineOfFireTest.ExactDiagonalBatchAllocatesNothing` asserts 0 bytes around the batch call alone.

| workload | pairs | p50 | p95 | p99 | blocked | alloc per batch |
|---|---|---|---|---|---|---|
| random | 100 | 0.204 ms | 0.334 ms | 0.345 ms | 48 | 40 B |
| random | 500 | 1.146 ms | 1.781 ms | 2.074 ms | 277 | 40 B |
| random | 1,000 | 2.171 ms | 3.345 ms | 4.058 ms | 590 | 40 B |
| diagonal | 100 | 0.243 ms | 0.280 ms | 0.382 ms | 78 | 40 B |
| diagonal | 500 | 1.338 ms | 1.552 ms | 2.242 ms | 419 | 40 B |
| diagonal | 1,000 | 2.666 ms | 2.864 ms | 4.209 ms | 853 | 40 B |

Findings:

- Cost is linear in pairs, about 2-3 us per pair in a Debug build, for both workloads; the exact-corner path costs about 20% more
  than random shots and allocates nothing.
- The whole batch is one managed call over one snapshot, so no engine call or language crossing happens per attacker.
- No budget miss is attributed to this query, so no native promotion is proposed (ADR-026).
