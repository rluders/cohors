# 06 — Roadmap

Milestones are defined by deliverables, tests, and acceptance criteria, not calendar estimates. The
numbering below is the same as the execution plan; task scope is in [`../execution/`](../execution/README.md)
and the ordered task list with status is in [`../execution/SEQUENCE.md`](../execution/SEQUENCE.md).

Each milestone ends with a demonstrable feature scene in 2D and 3D (see §Demos in SEQUENCE.md) and,
from M0.5 onward, a comparison against the budgets in `10-performance-budgets.md`. The GDScript
prototype is replaced, not preserved (ADR-027).

| Milestone | Deliverable | Required C++ kernels ported here |
|---|---|---|
| **M0 — Foundation** | Godot 4.8 .NET pin, C# project, CI (.NET build, headless import, desktop exports), GdUnit4, benchmark harness, plugin registration table, spatial adapter, input seam, 2D sandbox, demo launcher | — |
| **M0.5 — Baseline** | Reference workloads (2D and 3D), baseline report, frozen budgets and reference hardware, non-blocking CI perf check | — |
| **M1 — Contracts** | `EntityId`, `EntityRegistry`, typed components, `EventChannel`/`GameEvent`, `ModuleRegistry`, ID-based selection and command queue, 2D selection, no global autoload state | — |
| **M2 — Navigation** | Backend contract and profiles, navmesh backends, chunked `NavigationWorld`, editor bake, obstacle updates, A*/Dijkstra, flow fields, native scaffold, overlays | grid queries, A*/Dijkstra, flow fields |
| **M3 — Movement** | Movement backend replacing `NavigationAgent`, spatial hash, steering/avoidance, formations, 1k crowd scene | spatial hash, steering/avoidance and batch movement |
| **M4 — Simulation** | Fixed-tick `SimulationWorld`, single ID allocator, SoA storage, snapshots, Node and MultiMesh presentation, ID-based selection on snapshots, replay tests, tick-tier decision, 5k report | none required (tick/storage decided by M4-08) |
| **M5 — Vision** | Grid vision backend, fog and minimap from IDs, no per-unit vision nodes, 2D/3D parity | grid vision |
| **M6 — Gameplay** | Damage, attack/targeting, projectiles, economy, production, squads and abilities, two feature demos | none required |
| **M7 — Editor and release** | Editor module UI and validation, debug dock, docs pass and changelog, `0.1.0` release, 5k/10k report and console decision (report: [performance/scale](../../performance/scale/README.md); console deferred, 10k report only) | — |

## Cross-cutting rules

Every task ships tests; performance-relevant tasks ship a benchmark against the baseline; public
behaviour changes update `website/content/docs/` and the affected demo scene in the same PR; replaced
prototype code is deleted in the same PR.

## Later, optional (post-`0.1.0`)

- A graph editor for abilities and behaviours.
- HPA* for large maps.
- ORCA avoidance, if M3 shows a need.
- Editor map-authoring tools (#46).
- Multiplayer (ADR-020).
