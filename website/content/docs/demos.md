---
title: Demos
description: Technical feature scenes that show each module in 2D and 3D.
---

The demos are **technical feature scenes, not a game**. Each one isolates a feature, ships as a 2D
and a 3D scene sharing the same scripts, and has a README describing what to look at and the
controls. A launcher scene lists them.

| Demo | Shows | Milestone |
|---|---|---|
| Sandbox | camera, input, 2D/3D spatial adapter | M0 |
| Selection | click and box selection, ID-based orders | M1 |
| Navigation | grid bake, costs, A* paths, flow fields, debug overlays | M2 |
| Movement | steering, arrival, formations | M3 |
| Crowd | 1,000 units through a choke point | M3 |
| Simulation | 5,000 units drawn from snapshots | M4 |
| Vision | grid fog of war, reveal, minimap | M5 |
| Economy | collection, depletion, production queues | M6 |
| Combat | squads, attacks, projectiles, abilities | M6 |

The first piece of the Sandbox is in: `godot/demo/sandbox/sandbox_2d.tscn` shows one unit on a grid,
placed through the 2D spatial adapter, with a `CameraController2D` that pans (arrow keys, screen edges)
and zooms (mouse wheel), stopping at the map edges. Click or drag a box to select, in both sandboxes,
through the shared `SelectionManager`; right-click issues a command in 3D. The project opens the launcher (`demo/launcher.tscn`), which lists every demo; the Sandbox 3D scene is
still the prototype scene described in [Prototype status](./prototype-status). Performance workloads live in `benchmarks/`, not in the demos.

The Navigation demo (`demo/navigation/`, launcher entry "Navigation overlay") shows a 2D and a 3D grid
with walls, a costed patch, the grid backend, runtime obstacles, and the
[debug overlays](./systems/navigation#debug-overlays). Left click sets the flow goal and path end; right
click toggles a wall and the overlay shows the chunk revision change.
