---
title: Roadmap
description: Milestones from foundation to the first release.
---

Milestones are defined by deliverables, not dates. Live status, the next task, and blocked items are
tracked in the repository's
[development sequence](https://github.com/rluders/cohors/blob/main/docs/planning/execution/SEQUENCE.md)
and on the [GitHub milestones](https://github.com/rluders/cohors/milestones).

| Milestone | Delivers | Status |
|---|---|---|
| M0 Foundation | Godot 4.8 .NET pin, C# project, CI, tests, benchmark harness, 2D/3D sandbox, demo launcher | In progress |
| M0.5 Baseline | Reference workloads, baseline measurements, frozen performance budgets | Planned |
| M1 Contracts | Entity IDs, typed components, event channels, module registry, ID-based selection and commands | Planned |
| M2 Navigation | Grid and navmesh backends, A*, Dijkstra, flow fields, native kernels, overlays | Planned |
| M3 Movement | Steering, avoidance, spatial hash, formations, 1k crowd | Planned |
| M4 Simulation | Fixed-tick simulation, snapshots, MultiMesh presentation, 5k demo | Planned |
| M5 Vision | Grid fog of war and minimap without per-unit nodes | Planned |
| M6 Gameplay | Combat, economy, production, squads, abilities | Planned |
| M7 Release | Editor tooling, debug dock, full docs, `0.1.0` release, 5k/10k report | Planned |

Not planned before `0.1.0`: multiplayer, browser and mobile targets, game UI, and map-authoring tools.
