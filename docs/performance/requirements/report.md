# Requirement evaluation cost (M8-05)

Raw output: [raw.txt](raw.txt). Reproduce:
`COHORS_REQ_BENCH=1 COHORS_REQ_BENCH_OUT=$PWD/docs/performance/requirements/raw.txt dotnet test godot/RTSFramework.csproj --no-build --settings godot/.runsettings --filter "FullyQualifiedName~RequirementBenchmarkTest"`
(`godot/tests/csharp/RequirementBenchmarkTest.cs`).

- Environment: .NET 10, Debug build (the test project config), Linux, 6 vCPUs on a shared VM; absolute times are noisy.
- Trees: *shallow* = `All` of 8 `integer_at_least` predicates (9 nodes); *deep* = 24 alternating `All`/`Any`/`Not(Not)`
  levels with one predicate per level (about 60 nodes, depth 25). Every predicate passes, so the failure list stays
  empty; failing trees additionally allocate one `RequirementFailure` per reported reason.
- 200 warm-up evaluations, then N timed `Evaluate` calls (one stopwatch sample each); p50/p95/p99 over those N.
  Allocations are `GC.GetAllocatedBytesForCurrentThread` per evaluation. One context is reused, so context construction is excluded.

| N | tree | mode | p50 | p95 | p99 | alloc/eval |
|---|---|---|---|---|---|---|
| 100 | shallow | short-circuit | 2.1 us | 2.6 us | 2.9 us | 584 B |
| 100 | deep | short-circuit | 7.2 us | 12.0 us | 36.1 us | 4392 B |
| 1k | shallow | short-circuit | 2.1 us | 5.1 us | 9.7 us | 584 B |
| 1k | deep | short-circuit | 5.6 us | 6.8 us | 14.4 us | 4392 B |
| 10k | shallow | short-circuit | 3.7 us | 4.6 us | 6.0 us | 584 B |
| 10k | deep | short-circuit | 5.6 us | 10.5 us | 14.6 us | 4392 B |
| 10k | shallow | diagnostic | 2.0 us | 3.2 us | 4.0 us | 584 B |
| 10k | deep | diagnostic | 5.4 us | 5.9 us | 11.5 us | 4392 B |

(100 and 1k diagnostic rows are in raw.txt and match.)

Findings: an evaluation costs a few microseconds. Each call re-validates the tree and builds `path + "/" + i` strings
per node, which accounts for the allocations (about 65 B per node on the deep tree); with all-passing trees
short-circuit and diagnostic mode are identical. No performance target exists for this module, so none is claimed, and
nothing is optimised here: caching a validated tree and lazily building paths are options if a profile of a real
game shows the gate checks matter. No native (C++) tier is proposed (ADR-026 requires evidence this does not provide).
