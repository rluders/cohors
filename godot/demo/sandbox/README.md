# Sandbox

Technical boot proof for the 2D and 3D paths (M0-09). It is not a game.

| Scene | Shows |
|---|---|
| `sandbox_2d.tscn` | A `Node2D` world: grid ground, one unit, a `Camera2D`. The unit's position and facing are set through `SpatialAdapter2D` (C-03), the same calling code a 3D unit uses. |
| `../game.tscn` | The prototype 3D scene (moves to `sandbox_3d.tscn` in M0-11). |

Controls (shared input actions from `project.godot`):

- Pan: arrow keys (`ui_left/right/up/down`) or move the mouse to a screen edge.
- Zoom: mouse wheel (`zoom_in`, `zoom_out`).
- `select` and `command` exist but do nothing yet (M1-08, M1-09).

The camera stops at the ground's edges (camera limits = ground bounds), so edge scrolling is easy to
test on a small map.

Run it from the editor (open `sandbox_2d.tscn`, press F6), or headless:

```sh
godot --headless --path godot res://demo/sandbox/sandbox_2d.tscn --quit-after 60
```

The boot check is `tests/gdscript/test_sandbox_boot.gd`.
