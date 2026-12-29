# HUD (#416)

| Scene | What it shows |
| --- | --- |
| `hud_2d.tscn` | the base-builder scenario with the resource bar, the selection panel, the control group bar, the production queue and the minimap frame under one `HudContext` (`Node2D` visuals, a `CameraController2D`) |
| `hud_3d.tscn` | the same in 3D (`Node3D` visuals, a `CameraController` rig); same script |

`hud_demo.gd` extends `demo/base_builder/base_builder_demo.gd`: the same building, mine, queue, population and
research, plus the HUD pieces of #401 that exist (#412 resource bar, #413 selection panel, #414 control group bar and
production queue, #416 minimap frame). The base builder's registry, `SelectionManager` and `CommandManager` drive
them; this demo adds a `DamageableComponent` on every host (on the combat channel), footmen that see and take
orders, a ground collider, a camera rig and raids.

- **Selection.** Space selects every footman; click a card of the selection panel to narrow it. Ctrl+1..9 saves a
  control group, 1..9 recalls it, a double click on the bar centres the camera on it.
- **Orders.** Right click on the ground orders the selection through the `CommandManager` (Shift: a waypoint; A
  held: attack-move). M starts MOVE targeting. With nothing selected, a right click rallies the building.
- **Minimap.** Left click or drag pans the camera; right click orders the selection there (the targeted order
  while targeting). The outline is what the camera shows.
- **Alerts.** A raid every 4 s (and T) hits one of your entities on the combat channel; the minimap pings it,
  once per place within the alert interval.
- **Production.** The production queue shows the selected building's queue (cancel, the population block,
  Set rally).
- **Theme.** Y (or the button) swaps `addons/cohors/ui/theme/hud_theme.tres` with `hud_theme_alt.tres`: the look
  changes, the state does not.

The `Minimap` maps the world from (0, 0) to the `VisionManager`'s `fog_size`: the 2D world is in pixels from (0,
0); the 3D root is moved by `OFFSET_3D` so the base builder's world, centred on its origin, lies inside the map.
The command card (#415) joins this demo when it lands.
