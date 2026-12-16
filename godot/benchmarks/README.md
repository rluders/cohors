# Benchmarks

Harness, scenarios, and baseline tooling. Full documentation: [docs/benchmarks.md](../../docs/benchmarks.md).

| Path | What |
|---|---|
| `benchmark_runner.gd`, `benchmark_harness.gd`, `benchmark_report.gd` | headless/windowed runner, harness, report schema (C-20, M0-05) |
| `scenarios/` | `smoke_empty_ticks`, `reference_2d`, `reference_3d` (M0.5-01), `grid_pathfinding` (M2-06), `flow_field_vs_astar` (M2-07), `grid_pathfinding_backends` (M2-09), `flow_field_backends` (M2-10), `spatial_hash` (M3-03), `spatial_hash_backends` (M3-04), `steering_backends` (M3-05), `entity_storage` (M4-02) |
| `baseline/` | baseline aggregation (M0.5-02) |

Benchmarks run locally on the [reference hardware](../../docs/performance/reference-hardware.md), never
on CI. Compare results against the approved budgets in
[plan/10](../../docs/planning/plan/10-performance-budgets.md).
