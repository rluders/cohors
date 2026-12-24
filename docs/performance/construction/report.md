# Placement batches and construction-site work (M8-04)

Raw output: [raw.txt](raw.txt). Reproduce (local only, not part of CI):
`COHORS_CONSTRUCTION_BENCH=1 COHORS_CONSTRUCTION_BENCH_OUT=$PWD/docs/performance/construction/raw.txt GODOT=/usr/local/bin/godot dotnet test godot/Cohors.csproj --settings godot/.runsettings --filter "FullyQualifiedName~ConstructionBenchmarkTest"`
(`godot/tests/csharp/ConstructionBenchmarkTest.cs`).

- Setup: .NET 10.0.405, Debug build (the test project config), Linux 7.3.7, 6 vCPUs on a shared build VM, so absolute
  times are noisy. This is **not** the [reference machine](../reference-hardware.md); no reference-machine numbers
  exist for this workload yet, and no budget or baseline is claimed.
- What is measured: the C# core (`ConstructionSystem`, `PlacementValidator`) with a benchmark-only adapter: a flat
  256x256 cell array where a footprint covers every cell its bounds touch, and one pure constraint. The adapter is
  part of the cost; a game's own adapter will differ. `ConstructionBridge` (GDScript) is not measured.
- Placement workloads: 2x2 footprints at random cell corners and random quarter turns over a world that already
  holds 2,000 committed sites (fixed seed 2178), so requests overlap earlier sites and each other.
  - `preview_batch`: one `Preview` per request, read-only, 500 timed batches after 20 warm-up.
  - `commit_batch`: one `CommitBatch` call on a fresh world per sample (setup not timed), 200 timed samples after 10
    warm-up. `accepted_first` is the first sample's accepted count.
- Site workloads: 1,000 live sites that never complete.
  - `contribute_tick`: 1,000 `Contribute` calls per tick (one builder per site, 3 work each), 500 timed ticks.
  - `passive_step`: one `Step()` with `PassiveWorkPerTick = 1` on every site, 500 timed ticks.
- Allocations are `GC.GetAllocatedBytesForCurrentThread` per iteration; for the per-sample workloads that includes the
  40 B `Stopwatch` object the harness creates.

| workload | size | p50 | p95 | p99 | alloc per iteration |
|---|---|---|---|---|---|
| preview_batch | 100 requests (78 accepted) | 0.061 ms | 0.079 ms | 0.094 ms | 28.5 KB |
| preview_batch | 500 requests (383 accepted) | 0.312 ms | 0.350 ms | 0.875 ms | 143.7 KB |
| preview_batch | 1,000 requests (773 accepted) | 0.607 ms | 0.676 ms | 1.199 ms | 286.2 KB |
| commit_batch | 100 requests (78 accepted) | 0.106 ms | 1.265 ms | 1.856 ms | 50.8 KB |
| commit_batch | 500 requests (378 accepted) | 0.549 ms | 2.916 ms | 5.416 ms | 625.9 KB |
| commit_batch | 1,000 requests (742 accepted) | 1.053 ms | 5.038 ms | 6.551 ms | 876.7 KB |
| contribute_tick | 1,000 sites, 1,000 contributions | 0.148 ms | 0.168 ms | 0.219 ms | 40 B |
| passive_step | 1,000 sites | 0.027 ms | 0.036 ms | 0.051 ms | 8.07 KB |

Findings:

- Previews and commits cost about 0.6 us and 1 us per request at p50, linear in batch size. Each preview allocates
  about 290 B: the world-space `PlacementShape` and its outline, the violation list and the `PlacementResult`. A commit
  adds the site record and its event copy.
- The `commit_batch` tail (p95 several times p50) comes with the fresh 512 KB cell array and 2,000 setup commits per
  sample, which make the GC run between and during samples; the batch itself allocates up to ~0.9 MB per 1,000 requests.
- Contributions allocate nothing per call: 1,000 builders cost about 0.15 ms per tick.
- `Step()` allocates one array per tick (`_order.ToArray()`, the snapshot that lets sinks cancel sites while it walks;
  8 KB for 1,000 sites). Placement is not per frame, so no change is proposed here; a pooled snapshot is the obvious
  fix if a profile ever names it.
- No budget miss is attributed to this module, so no native promotion is proposed (ADR-026).
