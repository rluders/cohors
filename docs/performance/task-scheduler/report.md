# Task scheduler cost (M8-01, C-23)

Raw output: [raw.txt](raw.txt). Reproduce:
`COHORS_TASK_BENCH=1 COHORS_TASK_BENCH_OUT=docs/performance/task-scheduler/raw.txt dotnet test godot/Cohors.csproj --no-build --settings godot/.runsettings --filter "FullyQualifiedName~TaskSchedulerBenchmarkTest"`
(`godot/tests/csharp/TaskSchedulerBenchmarkTest.cs`).

- Code: branch `amaru/214-m8-01-add-a-generic-task-lifecycle-and` on base `727e4ee` plus the review fixes; .NET 10, Debug build
  (the test project config), Linux 7.3.7, 6 vCPUs on a shared VM, so absolute times are noisy.
- Workload: N tasks and N owners (N = 100, 1000, 10000), priorities 0..3, no providers, 5 warm-up steps, then 30 timed
  `Step` calls (one stopwatch sample per tick; percentiles over those 30, so p99 is effectively the max). Allocations are
  `GC.GetAllocatedBytesForCurrentThread` per tick. Handler work is trivial, so this measures the scheduler only; a GDScript
  handler adds a cross-language call per eligibility check.
- `all_eligible`: every owner accepts every task (tasks finish after 3 ticks). `mostly_ineligible`: no owner accepts any task,
  the worst case for the scan.

| N | case | p50 | p95 | p99 | max checks/tick | alloc/tick |
|---|---|---|---|---|---|---|
| 100 | all eligible | 0.022 ms | 0.096 ms | 0.200 ms | 100 | 3.9 KB |
| 100 | ineligible, budget 10000 | 0.913 ms | 1.025 ms | 1.032 ms | 10000 | 3.5 KB |
| 1k | all eligible | 0.228 ms | 0.920 ms | 2.299 ms | 1000 | 38 KB |
| 1k | ineligible, budget 10000 | 1.775 ms | 1.805 ms | 2.712 ms | 10000 | 33 KB |
| 1k | ineligible, unbounded | 73.5 ms | 77.5 ms | 87.5 ms | 1,000,000 | 33 KB |
| 10k | all eligible | 0.806 ms | 6.124 ms | 27.245 ms | 10000 | 382 KB |
| 10k | ineligible, budget 10000 | 11.775 ms | 14.574 ms | 18.179 ms | 10000 | 337 KB |
| 10k | ineligible, unbounded | 8503 ms | 9240 ms | 9326 ms | 100,000,000 | 337 KB |

Findings: without a bound the all-ineligible case is pending x free owners per tick (8.5 s at 10k, as the review predicted).
`MaxEligibilityChecksPerStep` (default 10,000) caps it; the all-ineligible 10k case costs about 12 ms per tick, mostly the
per-tick sort and copy of the pending set plus the budgeted checks. No performance target exists for this module, so none is
claimed; the remaining cost (sorting all pending tasks each tick, per-tick allocations) is not optimised here.
