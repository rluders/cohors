# Movement

Technical feature scenes for unit movement (M3-02). They are not a game. Open them from the launcher
(`demo/launcher.tscn`) or directly.

| Scene | Shows |
|---|---|
| `movement_2d.tscn` | four `UnitEntity2D` units on a 40×30 grid with two walls: grid paths, seek and arrive, separation, and facing smoothing through one `MovementSystem` |
| `movement_3d.tscn` | the same with `UnitEntity` on the (x, z) plane; same script, same movement code |

No unit has a `NavigationAgent2D` or `NavigationAgent3D`: paths come from the grid backend (C-07),
and the `MovementSystem` steps every unit in one batch per tick (C-09). It is the only movement
owner (M3-08): the sandbox `Soldier`'s state machine only starts, stops, and observes orders, and a
second order replaces the first instead of doubling the speed.

**Controls:**
- Left click moves every unit to the point. The overlay draws the path of the first unit.

The scene is built in code by `movement_demo.gd`. See `docs/movement.md` ("Units and the movement
system").
