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
| M0 Foundation | Godot 4.8 .NET pin, C# project, CI, tests, benchmark harness, 2D/3D sandbox, demo launcher | Done |
| M0.5 Baseline | Reference workloads, baseline measurements, frozen performance budgets | Done |
| M1 Contracts | Entity IDs, typed components, event channels, module registry, ID-based selection and commands | Done |
| M2 Navigation | Grid and navmesh backends, A*, Dijkstra, flow fields, native kernels, overlays | Done |
| M3 Movement | Steering, avoidance, spatial hash, formations, 1k crowd | Done |
| M4 Simulation | Fixed-tick simulation, snapshots, MultiMesh presentation, 5k demo | Done |
| M5 Vision | Grid fog of war and minimap without per-unit nodes | Done |
| M6 Gameplay | Combat, economy, production, squads, abilities | Done |
| M7 Release | Editor tooling, debug dock, full docs, `0.1.0` release preparation, 5k/10k report | Done |
| M8 Gameplay follow-up | Tasks and queued orders, harvesting, construction, prerequisites, 3D line of sight, line of fire, cover and terrain | Done |
| M9 Entity composition | Squads, containment and garrisons, ownership and capture, control points | Done |
| M10 Abilities and progression | Attributes and modifiers, ability runtime, status effects, team modifiers, upgrades and unlocks | Done |
| M11 World control | Movement domains, resource sources and salvage, logistics networks | Done |
| M12 Documentation | API reference, tutorials and changelog | Done |
| `0.1.0` gaps | Typed damage, target layers, area damage, target acquisition and stances, attack-move and hold, population, rally points, match rules, height in 3D (#337 to #357) | Done |

Not planned before `0.1.0`: multiplayer, browser and mobile targets, game UI, and a map editor. The `0.1.0` tag is pushed once the release checks pass.
