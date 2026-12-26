# Movement

Technical feature scenes for unit movement (M3-02). They are not a game. Open them from the launcher
(`demo/launcher.tscn`) or directly.

| Scene | Shows |
|---|---|
| `movement_2d.tscn` | four `UnitEntity2D` units on a 40×30 grid with two walls: grid paths, seek and arrive, separation, and facing smoothing through one `MovementSystem` |
| `movement_3d.tscn` | the same with `UnitEntity` on the (x, z) plane; same script, same movement code. Each unit shows the infantry model from the demo model kit (`demo/common/assets/models/`), 1 m tall like the capsule it replaced |

No unit has a `NavigationAgent2D` or `NavigationAgent3D`: paths come from the grid backend (C-07),
and the `MovementSystem` steps every unit in one batch per tick (C-09). It is the only movement
owner (M3-08): the sandbox `Soldier`'s state machine only starts, stops, and observes orders, and a
second order replaces the first instead of doubling the speed.

**Controls:**
- Left click moves every unit to the point. The overlay draws the path of the first unit.
- S toggles a slow (x0.5 `movement_speed`) on every unit; R toggles a root (x0) on the first unit. A rooted
  unit stands still and keeps its order; it goes on when the root is lifted. The label shows each unit's
  effective max speed.

The speed modifiers (#342) are `AttributeBridge` modifiers on a `movement_speed` attribute, bound with
`MovementSystem.bind_attributes`; the movement code reads them each tick. The values are the demo's own.

The scene is built in code by `movement_demo.gd`. See `docs/movement.md` ("Units and the movement
system").

`movement_map.tres` is the field as a `MapDefinition` (#404): the same grid the demo builds, two starts at
opposite corners and a gold spawn by each. It passes `validate_project.gd`; the walls leave a way round.
