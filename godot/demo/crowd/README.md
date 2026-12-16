# Crowd

Technical stress scenes for the movement path at 1,000 units (M3-09). They are not a game. Open them
from the launcher (`demo/launcher.tscn`) or directly.

| Scene | Shows |
|---|---|
| `crowd_2d.tscn` | 1,000 `UnitEntity2D` units cross a 2-cell wall through one 8-cell gap and come back |
| `crowd_3d.tscn` | the same route with `UnitEntity` on the (x, z) plane; same script, same movement code |

Every group order is a grid `FormationLayout` placed by `FormationAssignment` (C-11); paths come from
the grid backend (C-07); the `MovementSystem` steps all units in one batch per tick (C-09) with
neighbour lists from the spatial index (C-10), native when the C++ extension is loaded. The camera is
fixed. The units spawn from a seeded jitter, so a run repeats.

**Controls:** `S` switches the steering backend between C# and C++ while running; `R` restarts the
route.

The overlay shows the leg, how many units reached the destination, and the tick time. A leg that does
not finish within 120 simulated seconds is reported as a deadlock. The measured result (frame and tick
p50/p95/p99, per-phase cost, memory, both steering backends) comes from the benchmark scenarios
`crowd_2d` and `crowd_3d`; see [docs/performance/crowd](../../../docs/performance/crowd/README.md).

The world is `crowd_world.gd` (`CrowdWorld`); the benchmark scenarios reuse it.
