---
title: Demos
description: Technical feature scenes that show each module in 2D and 3D.
---

The demos are **technical feature scenes, not a game**. Each one isolates a feature, ships as a 2D
and a 3D scene sharing the same scripts (the map-authoring demos, Path scatter and Area scatter, are
3D only), and has a README describing what to look at and the controls. A launcher scene lists them.

| Demo | Shows | Milestone |
|---|---|---|
| Sandbox | camera, input, 2D/3D spatial adapter | M0 |
| Selection | click and box selection, ID-based orders | M1 |
| Navigation | grid bake, costs, A* paths, flow fields, debug overlays | M2 |
| Movement | steering, arrival, formations; S slows every unit and R roots one through the `movement_speed` attribute (#342) | M3 |
| Crowd | 1,000 units through a choke point | M3 |
| Simulation | 5,000 units drawn from snapshots | M4 |
| Vision | grid fog of war, reveal, minimap | M5 |
| Base builder | place a building, harvest, queue and produce a unit; a HUD resource bar with gold and population, highlighted while population holds the queue (#343, #412); new units leave by a free exit cell and walk to the rally point (#344); research an armor upgrade in the same queue, on living and later units (#444) | M6 |
| Combat and squads | two squads in formation take squad orders; melee, projectiles and a cooldown-bound ability destroy a target (M6-08); typed damage against armor classes (#337), an arcing shell with splash (#341), an energy shield on the target that absorbs, breaks and regenerates (#378), red units that pick their own targets by stance (#339), and a VICTORY / DEFEAT banner from the match rules (#345); debug overlay | M6 |
| Downed and rescue | a turret puts three soldiers down instead of destroying them; a medic rescues two before they bleed out and is too late for the third, whose kill goes to the turret (#455) | M6 |
| Projectiles | instant, travelling and arcing projectiles resolved by the simulation (M6-03), hitting a ground target and an aircraft at altitude in 3D (#353) | M6 |
| Line of fire | a wall blocks a shot until it is destroyed (M8-08) | M8 |
| Harvesting | collectors gather and deliver as tasks, game-owned policies, cancel and reassign (M8-03) | M8 |
| Squads | two squads and individual units on one squad registry: squad orders, transfer, despawn, dissolve (M9-01) | M9 |
| Team modifiers | two teams with a doctrine each: passive modifier and strategic ability (M10-04) | M10 |
| Construction | placement preview and commit, builder work, cancellation, the host spawning the building (M8-04) | M8 |
| Path scatter | fence posts and seeded trees placed along `Path3D`s by `PathScatter3D`, snapped to the ground (#46) | — |
| Area scatter | seeded grass, bushes and rocks over an 80 × 80 m map by `AreaScatter3D` as chunked MultiMeshes: a noise mask, exclusions around a base and a resource field, rocks on blocked navigation cells; a click places a building and clears the cover under it (#379) | — |
| Formation layouts | line, grid, wedge and circle `FormationLayout` slots from their preview descriptions (M3-06) | M3 |
| Presentation adapters | one node unit bound to an `EntityId`, driven by a snapshot with explicit interpolation (M4-04) | M4 |
| MultiMesh crowd | 1,000 units drawn from snapshots through one `MultiMesh`, no per-unit nodes (M4-05) | M4 |
| Cover and terrain | directional cover queries with light and heavy walls and terrain tags; a demo-owned policy turns the facts into a multiplier (M8-09) | M8 |
| Cover positions | a squad finds positions in cover behind low walls, two searches per tick, one cell per unit; each unit re-checks its cell, and a flank threat or a destroyed wall sends it to a new one (#452) | — |
| Suppression | a blue firing line pins an advancing red group with harmless shots and near misses; `suppressed` and `pinned` hold status effects that slow and then stop each unit, the unit in cover takes half, and a cease fire lets them recover (#453) | — |
| Control points | two squads capture, contest and neutralize three control points through the ownership service (M11-02) | M9 |
| Movement domains | a ground, a water and an air unit on their own backends, with a ridge, a lake and a structure; line of fire and height-aware vision between them (M11-01, #346, #351, #352) | M11 |

The first piece of the Sandbox is in: `godot/demo/sandbox/sandbox_2d.tscn` shows one unit on a grid,
placed through the 2D spatial adapter, with a `CameraController2D` that pans (arrow keys, screen edges)
and zooms (mouse wheel), stopping at the map edges. Click or drag a box to select, in both sandboxes,
through the shared `SelectionManager`; Ctrl+0–9 saves a control group, 0–9 recalls it, and a quick second press centres the camera on it. Right-click issues a command in 3D. The project opens the launcher (`demo/launcher.tscn`), which lists every demo; the Sandbox 3D scene is
still the prototype scene described in [Prototype status](./prototype-status.md). Performance workloads live in `benchmarks/`, not in the demos.

The Navigation demo (`demo/navigation/`, launcher entry "Navigation overlay") shows a 2D and a 3D grid
with walls, a costed patch, the grid backend, runtime obstacles, and the
[debug overlays](./systems/navigation.mdx#debug-overlays). Left click sets the flow goal and path end; right
click toggles a wall and the overlay shows the chunk revision change.

The Team modifiers demo (`demo/teams/`, launcher entry "Team modifiers") gives two teams a doctrine as data
on their team, with no commander entity, through [`TeamContextBridge`](./systems/gameplay.mdx#team-modifiers): red
units get build speed x1.5 and red holds a barrage, blue units get +0.25 and blue holds a recon sweep; each
unit's marker is scaled by its build speed as read through the team adapter (nothing is built). Both
abilities run through the ability runtime, which owns their cooldowns. Left click fires the red barrage at the
point, right click the blue recon; R revokes or re-grants the red doctrine and E eliminates blue. Every change
applies at the next tick.
