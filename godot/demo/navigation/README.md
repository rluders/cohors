# Navigation

Technical feature scenes for the grid navigation stack (M2). They are not a game. Open them from the
launcher (`demo/launcher.tscn`) or directly.

| Scene | Shows |
|---|---|
| `navigation_overlay_2d.tscn` | a 40×30 grid with walls and a costed patch, the grid backend, runtime obstacles, and `NavigationGridOverlay2D` with flow arrows and a path |
| `navigation_overlay_3d.tscn` | the same on the (x, z) plane with `NavigationGridOverlay3D` |

**Controls:**
- Left click sets the flow goal and the path end.
- Right click toggles a wall cell; the overlay shows the chunk revision change.
- Hovering shows the cell's cost, state, revision, flow direction, and the profile in use.

The grid is built in code by `navigation_overlay_demo.gd`. See `docs/navigation.md` (sections
"Debug overlays" and "Runtime obstacles").
