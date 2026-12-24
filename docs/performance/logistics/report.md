# Logistics query cost (M11-05)

Raw output: [raw.txt](raw.txt). Reproduce:
`COHORS_LOGISTICS_BENCH=1 COHORS_LOGISTICS_BENCH_OUT=docs/performance/logistics/raw.txt dotnet test godot/Cohors.csproj --no-build --settings godot/.runsettings --filter "FullyQualifiedName~LogisticsBenchmarkTest"`
(`godot/tests/csharp/LogisticsBenchmarkTest.cs`).

- .NET 10, Debug build (the test project config), 6 vCPUs on a shared VM, so absolute times are noisy.
- Graph: a grid of N nodes with both directions on every neighbour link (about 4 edges per node), capacity 1..4, cost 1..3,
  all public. Queries pick random source/target pairs (fixed seed) and are all `Current` snapshot reads; the benchmark
  aborts if fewer than 90% of the connectivity queries are connected, so it cannot time only blocked queries.
- Connectivity runs one lowest-cost search per distinct (source, requester) in the batch. Flow (demand 4) runs one
  max-flow per query. 2 warm-up batches, then 20 timed batches (5 at 10k nodes with batch 256).

| nodes | edges | batch | connectivity p50 | per query | flow p50 | per query |
|---|---|---|---|---|---|---|
| 100 | 360 | 1 | 0.12 ms | 118 us | 0.12 ms | 122 us |
| 100 | 360 | 256 | 3.7 ms | 14 us | 23.8 ms | 93 us |
| 1k | 3,872 | 1 | 0.43 ms | 431 us | 1.0 ms | 1.0 ms |
| 1k | 3,872 | 256 | 107 ms | 417 us | 256 ms | 1.0 ms |
| 10k | 39,600 | 1 | 8.1 ms | 8.1 ms | 14.6 ms | 14.6 ms |
| 10k | 39,600 | 256 | 1.96 s | 7.7 ms | 3.43 s | 13.4 ms |

Findings: cost is linear in the batch size and roughly linear in graph size per search. Random sources rarely repeat, so
sharing a search only helps at 100 nodes. A 10k-node network answers one query in 8 to 15 ms, which is too slow to ask
hundreds per tick. `LogisticsQueryCache` serves a repeated query for free until the next revision change. No performance
target exists for this module, so none is claimed and nothing is optimised or proposed for native here; if a consumer needs
many queries per tick on large graphs, the next step is a per-source search shared across targets for flow, measured against
this baseline.
