# Area scatter

Technical feature scene for the `AreaScatter3D` map-authoring node (#379). It is not a game. Open it
from the launcher (`demo/launcher.tscn`) or directly.

| Scene | Shows |
|---|---|
| `area_scatter_3d.tscn` | One `AreaScatter3D` over an 80 × 80 m map with three layers: grass under a `NoiseTexture2D` mask, bushes on walkable navigation cells (3 m apart), and rocks on the cells of two blocked ridges. A circle around the base and a rectangle around the resource field stay empty. The cover is drawn by one `MultiMeshInstance3D` per layer, mesh and 32 m chunk. |

`area_scatter_demo.gd` builds the navigation grid (a `NavigationGridRuntime` with the two ridges blocked),
points the scatter at it, and times one regeneration; the label shows the instance count, the number of
MultiMesh nodes, and that time. Left click places a 6 × 6 m building and calls `clear_area()` under it.

The grass and the exclusions show in the editor; the bushes and rocks need the navigation grid, which the
script builds at runtime, so they appear when the scene runs.

Run it headless:

```sh
godot --headless --path godot res://demo/area_scatter/area_scatter_3d.tscn --quit-after 60
```

Checks: `tests/gdscript/test_area_scatter_3d.gd` (placement, masks, `clear_area`, limits, bake, the demo
scene) and `tests/gdscript/test_demo_launcher.gd` (boots every discovered demo scene).
