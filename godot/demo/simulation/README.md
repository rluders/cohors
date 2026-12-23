# Simulation (5,000 units)

Technical scenes for the simulation path at the 5k scale target (M4-09). They are not a game. Open them
from the launcher (`demo/launcher.tscn`) or directly.

| Scene | Shows |
|---|---|
| `simulation_2d.tscn` | 5,000 units simulated in a `SimulationWorld` and drawn by one `MultiMeshInstance2D` |
| `simulation_3d.tscn` | the same through `MultiMeshInstance3D`; same script, same world, same simulation |

The world is `simulation_demo_world.gd` (`SimulationDemoWorld`): units live in the C# `SimulationWorld`
behind the `SimulationFacade` (C-12), each tick is written to a double-buffered snapshot in one call
(C-13), and the MultiMesh backend draws it (C-14). There is **no Node per unit**; the overlay shows the
node count, which does not grow with the unit count. The tree around the units is the floor, the wall
blocks, the camera, and the managers.

The scenario is scripted and fixed: 5,000 units start in an 80-column block on the left of a 256 x 128 map,
one batched group order sends every unit to its slot in the mirrored block on the right through the one
17-cell gap in the wall, and the next leg sends them back. The camera is fixed and the spawn jitter is
seeded, so a run repeats from the commit and the seed.

**Controls:** left click or drag selects units (by ID, through the spatial index); right click sends the
selection to the point as one command; Shift + right click appends the point as a waypoint
(`OrderPolicy.APPEND`); `A` + right click attack-moves the selection (`Command.ATTACK_MOVE`, #340) and `H`
holds position (`Command.HOLD`; Shift + `H` holds at the end of the routes); `Ctrl` + `A` selects every unit;
`R` restarts the scenario. The routes of the selected units are drawn with numbered markers (`RouteMarkers2D` /
`RouteMarkers3D`, see `docs/orders.md`), attack-move legs in their own colour; the next scripted leg replaces
them. The demo has no enemies, so an attack-move walks like a move here: the engagement itself is
`AttackMoveDriver`'s (see `docs/orders.md`).

The overlay is a live read-out of the last tick (simulation, snapshot write, presentation update, and the
five simulation stages) and of the frame time. The measured result (frame and tick p50/p95/p99, stages,
memory, instance count, against the budgets and the M0.5 baseline) comes from the benchmark scenarios
`simulation_demo_2d` and `simulation_demo_3d`; see
[docs/performance/simulation-demo](../../../docs/performance/simulation-demo/README.md).
