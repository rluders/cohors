# Benchmarks

The benchmark harness (M0-05, contract C-20) runs one scenario headless on real engine frames and
writes a machine-readable report plus a Markdown rendering. Reference workloads (M0.5-01), baselines
(M0.5-02), budgets (M0.5-03), and the CI gate (M0.5-04) build on it.

## Run

```sh
godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
  --scenario smoke_empty_ticks [--out DIR] [--seed N] [--warmup N] [--frames N] [--runs N] \
  [--units N] [--run-index N]
```

- `--scenario <id>` loads `res://benchmarks/scenarios/<id>.gd`; `--scenario-path <res://…>` loads any
  script (tests use it for fixtures).
- `--units` and `--run-index` are passed to the scenario's optional `configure(options) -> String`
  (`unit_count`, `run_index`); a scenario without `configure` rejects them (exit 2).
- `--warmup` (default 30) frames per run are discarded; `--frames` (default 300) are measured;
  `--runs` (default 1) repeats setup → measure → teardown and pools the samples.
- Output: `DIR/report.json` and `DIR/report.md`. Default `DIR` is `user://benchmarks/<id>/`
  (on Linux `~/.local/share/godot/app_userdata/Cohors/benchmarks/<id>/`).
- Exit code: `0` scenario ran and the report is valid, `1` scenario failed or the report is invalid,
  `2` bad arguments or missing scenario.

CI runs the smoke scenario on every push and pull request, adds its Markdown to the job summary, and
uploads it as the `benchmark-smoke` artifact. It also checks that a failing fixture exits non-zero.
The smoke numbers measure harness overhead only; they are not budgets.

## Scenario contract — `IBenchmarkScenario` (C-20)

A method set, checked by `BenchmarkScenarioContract.missing_methods()`, so GDScript, C#, and
native-backed scenarios can conform:

| Method | Meaning |
|---|---|
| `get_id() -> String` | stable scenario ID |
| `get_dimension() -> String` | `"2d"`, `"3d"`, or `"none"` |
| `get_unit_count() -> int` | simulated units (0 for synthetic scenarios) |
| `setup(root: Node, seed: int) -> String` | build under `root`; `""` or the error |
| `tick() -> String` | advance the simulation one fixed step; `""` or the error |
| `get_system_timings() -> Dictionary` | `{system: usec in the last tick}`; may be empty |
| `teardown()` | free what `setup` created |
| *optional* `configure(options: Dictionary) -> String` | apply runner options before `setup` |
| *optional* `get_manifest() -> Dictionary` | workload manifest; copied into the report as `manifest` |

Each frame the harness awaits the next process frame, records the interval since the previous frame
(**frame time**), then times `tick()` (**simulation tick time**). Both use `Time.get_ticks_usec()`
(monotonic). Frame and tick are separate fields and are never summed. Percentiles are nearest-rank.

## Reference workloads (M0.5-01)

| Scenario | Workload | Units | Navigation |
|---|---|---|---|
| `reference_3d` | **legacy 3D**: the demo `Soldier` scene, current `UnitEntity` movement code | `--units` (100–2,000 measured; max 5,000) | `NavigationAgent3D` per unit, avoidance on |
| `reference_2d` | **synthetic 2D**: benchmark-only `ReferenceActor2D` mirroring the `UnitEntity` + `Soldier` movement math | same | `NavigationAgent2D` per unit, avoidance on |

The synthetic 2D workload estimates 2D cost; it is not production 2D movement (that is M3) and it
lives only under `benchmarks/`. Both share `ReferenceWorkload`
(`benchmarks/scenarios/common/reference_workload.gd`):

- **Map:** 100 m square, navigation grid of 4 m cells with holes for four box obstacles (a centre
  column with three gaps and one block on the right). 2D scales metres by 32 px.
- **Spawn:** row-major grid over the left area (`SPAWN_AREA`), each point jittered by up to 25 % of a
  cell from a generator seeded with `--seed`. The legacy unit code's `randf()` calls use the global
  generator, which the scenario also seeds.
- **Destinations:** every unit walks to its spawn point mirrored across x = 0 and back, forever
  (`mirror_x_ping_pong`); no input at run time.
- **Camera:** fixed. No HUD, fog, minimap, or selection in the scene; a test enforces an allowlist of
  node classes.
- **Start-up:** units spawn on the first tick after the navigation map serves the map's polygons; the
  warm-up frames absorb the spawn.

Each report carries a `manifest` (`cohors.reference_workload_manifest` v1): scenario, workload kind,
dimension, scene, unit scene, unit count, seed, run index, Godot build, map, spawn, and destination
pattern. The same manifest reproduces the same spawn pattern. Changing the map or patterns invalidates
comparisons with the baseline: bump `MANIFEST_VERSION` and re-baseline.

Note for readers of the 3D numbers: the legacy states print on every state change (`Idle`/`Move`), so
the 3D workload includes that logging cost; the 2D actor does not log.

## Report — `BenchmarkReport` (C-20), `schema_version` 1

Schema: [`godot/benchmarks/benchmark_report.schema.json`](../godot/benchmarks/benchmark_report.schema.json)
(JSON Schema 2020-12); the runner validates every report it writes with `BenchmarkReport.validate()`,
and a test keeps the two in step.

| Field | Content |
|---|---|
| `schema`, `schema_version` | `"cohors.benchmark_report"`, `1` |
| `status`, `error` | `"ok"` or `"failed"`; the error message when failed |
| `created_utc` | ISO 8601 UTC |
| `engine.version`, `engine.build` | engine version string with `.mono`/`.standard`, engine commit |
| `git_commit` | `$GITHUB_SHA`, else `git rev-parse HEAD`, else `"unknown"` |
| `scenario.id`, `.dimension`, `.unit_count` | from the scenario |
| `seed`, `warmup_frames`, `measured_frames`, `runs` | run parameters |
| `frame_ms`, `tick_ms` | `{p50, p95, p99, samples}` in milliseconds |
| `systems.<name>` | `{p50, p95, p99, samples}` per system the scenario reports |
| `memory.static_bytes`, `.static_peak_bytes` | Godot static memory at the end of the run |
| `notes` | free-form strings |

The schema is additive: new optional fields keep `schema_version`; removing or retyping a field bumps
it. Benchmarks live in `godot/benchmarks/` and are excluded from both export presets.
