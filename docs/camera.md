# Cameras (M1-10)

Both RTS cameras use the same input actions, so controls and demo docs are shared:

| Action | Effect |
|---|---|
| `ui_left/right/up/down` | pan |
| mouse at a screen edge | edge scroll |
| `zoom_in` / `zoom_out` (wheel) | zoom |
| `camera_rotate` | rotate (3D only) |

| Setting | 2D `CameraController2D` | 3D `CameraController` |
|---|---|---|
| Node | `Camera2D` subclass (`addons/cohors/features/camera/camera_controller_2d.gd`) | `camera_controller.tscn` rig around a `Camera3D` |
| Projection | the viewport's canvas transform; no ray | camera ray against physics and the ground plane |
| Pan speed | `pan_speed` in pixels per second, divided by zoom so it feels the same on screen | world units per second |
| Zoom | `zoom` scale between `min_zoom` and `max_zoom` in `zoom_step` steps | distance to the target |
| Bounds | `map_bounds` (`Rect2`, world pixels): clamps the camera centre and sets the `limit_*` values; empty means unbounded | unchanged |
| Edge scroll | `edge_scroll_margin` px, clamped to a quarter of the smaller viewport side, so a tiny window keeps a neutral middle | unchanged |
| Rotation | none: rotating a 2D RTS camera is not meaningful | yes |

The 3D camera is unchanged by M1-10. Only the 3D picking seam (`picking.gd`,
`picking_service_3d.gd`) reads `get_camera_3d()`; a test enforces it.
Tests: `tests/gdscript/test_selection_2d.gd`.
