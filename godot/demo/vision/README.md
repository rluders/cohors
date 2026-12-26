# Vision

Technical feature scenes for grid vision (M5). They are not a game. Open them from the launcher
(`demo/launcher.tscn`) or directly.

| Scene | Shows |
|---|---|
| `vision_overlay_2d.tscn` | a 40×30 grid with walls, three viewers (one with a 90° cone), enemies that hide and reveal, and `VisionOverlay2D` |
| `vision_overlay_3d.tscn` | the same on the (x, z) plane with `VisionOverlay3D`; enemy spheres appear and disappear with the grid result |

**Controls:** `O` toggles the overlay; `1`–`6` toggle hidden, explored, visible, blocked, radii, and
cones; left click moves the first viewer (explored cells stay after it leaves); `R` scans the point
under the mouse for 3 seconds and `M` marks the enemy behind the wall for 8 seconds (timed reveals, #446; `M`
again extends the mark).

See `docs/vision.md` ("2D/3D parity and the overlay").
