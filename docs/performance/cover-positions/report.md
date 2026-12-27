# Cover positions cost (#452)

Raw output: [raw.txt](raw.txt) (`debug` lines: the default test build; `optimized` lines: the same build with
`-p:Optimize=true`). Reproduce:
`COHORS_COVER_BENCH=1 COHORS_COVER_BENCH_OUT=docs/performance/cover-positions/raw.txt GODOT=/usr/local/bin/godot dotnet test godot/Cohors.csproj [-p:Optimize=true] --settings godot/.runsettings --filter "FullyQualifiedName~CoverPositionsBenchmarkTest"`
(`godot/tests/csharp/CoverPositionsBenchmarkTest.cs`).

- Setup: .NET 10, Linux 7.3.7, 6 vCPUs on a shared VM, so absolute times are noisy. Test packages exist only in the
  Debug configuration, so the optimized run is Debug with the JIT optimizer on. No baseline or target exists for this
  system and none is claimed.
- World: 128 × 128 cells of 1 unit, 256 short walls (1 × 4 cells, blocked, so occluders of unknown height), fixed seed.
- 200 units in the west half, 20 threats (height 1.5) in the east third. Each search: search radius 6 or 10 cells of
  walking, cover height 1, fire height 1.5, unit radius 0.3 (so every `CoverQuery` traces 9 rays), weights exposure 10,
  walk 0.1, target 0, no target.
- One sample = one `CoverPositionScheduler.Process` of all 200 queued searches (budget 200; each claims its best cell
  before the next runs), then one `CoverPositionFinder.CheckClaim` per unit against the 20 threats. 50 timed rounds
  after 5 warm-up; the claims are cleared between rounds.

| build | radius | batch of 200 p50 | p95 | per search p50 | check 200 claims p50 | cells scored per search | alloc per batch |
|---|---|---|---|---|---|---|---|
| debug | 6 | 1,637 ms | 1,701 ms | 8.18 ms | 320 ms | 7.0 | 12,800 B |
| debug | 10 | 1,747 ms | 1,957 ms | 8.73 ms | 323 ms | 7.1 | 12,800 B |
| optimized | 6 | 292 ms | 308 ms | 1.46 ms | 57.7 ms | 7.0 | 12,800 B |
| optimized | 10 | 307 ms | 328 ms | 1.53 ms | 55.9 ms | 7.1 | 12,800 B |

Findings:

- All 200 units got a cell of their own every round, and 199-200 of them held exposure ≤ 0.25 against all 20 threats.
- The cost is the cover rays, not the search. Reach (Dijkstra over at most 21 × 21 cells) and ranking are cheap; the
  bound order scores about 7 cells per search, and each scored cell costs one `CoverQuery` per threat (up to 20 × 9
  rays of 30-100 cells each). A larger radius barely changes the cost because the nearest covered cell is found first.
- One claim check is 20 `CoverQuery` calls: about 0.29 ms optimized (1.6 ms debug). Games re-check claims at an AI
  cadence, not every unit every tick.
- 200 units at once do not fit one frame: use the scheduler's budget. At about 1.5 ms per search (optimized), a budget
  of 4 searches per tick serves 200 units in 50 ticks. Fewer threats, a smaller unit radius (1 ray instead of 9) or
  fewer threats per unit (the nearest ones) cut the cost proportionally.
- Allocation: 64 B per search (the scheduler's queue node); the finder reuses its buffers.
- A faster ray traversal in `CoverQuery` (M8-09) would speed up searches and checks alike; it is not part of #452.
