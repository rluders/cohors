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
| Edge scroll | `edge_scroll_margin` (canvas units), clamped to a quarter of the smaller viewport side, so a tiny window keeps a neutral middle; `edge_scroll_enabled` | the same test, `CameraEdgeScroll` (#381) |
| Rotation | none: rotating a 2D RTS camera is not meaningful | yes |

Both cameras call `CameraEdgeScroll.direction` with the mouse position and the viewport's visible
rectangle, both in canvas units, so a stretch mode or `content_scale_factor` other than 1 does not
make the camera scroll early or drift (#381); the 3D rig maps screen y to world z.

Apart from edge scrolling, the 3D camera is unchanged by M1-10. Only the 3D picking seam (`picking.gd`,
`picking_service_3d.gd`) reads `get_camera_3d()`; a test enforces it.
Tests: `tests/gdscript/test_selection_2d.gd`, `tests/gdscript/test_camera_edge_scroll.gd` (content
scale factors 0.5, 1 and 2).
