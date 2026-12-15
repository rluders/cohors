# Sandbox

Technical boot proof for the 2D and 3D paths (M0-09, M0-11). It is not a game. Open it from the
launcher (`demo/launcher.tscn`, the project's main scene) or directly.

| Scene | Shows |
|---|---|
| `sandbox_2d.tscn` | A `Node2D` world: grid ground, one selectable unit, a `CameraController2D`, and the shared `SelectionManager`. The unit's position and facing are set through `SpatialAdapter2D` (C-03), the same calling code a 3D unit uses. |
| `sandbox_3d.tscn` | The prototype 3D scene, moved here in M0-11 unchanged; later tasks reduce it to the sandbox purpose. Shared units, scripts, materials, and textures live in `demo/common/`. |

Controls (shared input actions from `project.godot`):

- Pan: arrow keys (`ui_left/right/up/down`) or move the mouse to a screen edge.
- Zoom: mouse wheel (`zoom_in`, `zoom_out`).
- Select: left click or drag a box (`select`), in both sandboxes. Command: right click (`command`), 3D only.

The camera stops at the ground's edges (camera limits = ground bounds), so edge scrolling is easy to
test on a small map.

Run it from the editor (open `sandbox_2d.tscn`, press F6), or headless:

```sh
godot --headless --path godot res://demo/sandbox/sandbox_2d.tscn --quit-after 60
```

Checks: `tests/gdscript/test_sandbox_boot.gd` (2D scene) and `tests/gdscript/test_demo_launcher.gd`
(boots every scene in the launcher catalog).
