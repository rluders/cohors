# HUD kit (#401)

The HUD kit is a set of unstyled, data-bound `Control` scenes under `godot/addons/cohors/ui/` that a game
themes. #412 sets the structure every piece follows and ships the first one, the resource bar. The
selection panel (#413), control groups and production queue (#414), command card (#415) and minimap frame
(#416) follow the same rules.

Code: `ui/hud_context.gd` (`HudContext`), `ui/resource_bar/` (`ResourceBarModel`, `ResourceBar`,
`resource_bar.tscn`, `resource_bar_item.tscn`), `ui/theme/hud_theme.tres`. Tests:
`godot/tests/gdscript/test_hud_context.gd`, `test_resource_bar.gd`, and the base-builder acceptance in
`test_genre_demos.gd`. User guide: [website/content/docs/systems/hud.mdx](../website/content/docs/systems/hud.mdx).

## The structure every widget follows

- **One context.** A `HudContext` holds the modules the HUD reads: `selection` (`SelectionManager`),
  `commands` (`CommandManager`), `economy` (`EconomyModule`), `population` (`PopulationModule`), `abilities`
  (`AbilityRuntimeBridge`), the `selection`, `orders`, `combat`, `economy` and `production` channels, the
  `local_team`, and an optional `team_of(entity_id) -> int`. The nodes and channels are exports. The C#
  modules are `RefCounted`, so they cannot be exported; one `bind({...})` call sets any of them. An unknown
  key or a value of the wrong type is skipped with a warning, and `bound` tells the widgets to rebind.
- **Model plus scene.** Each widget is a `RefCounted` model plus a `Control` scene. The model connects to
  module signals and subscribes to channels, then turns them into display state (texts, counts, flags). It
  is tested without rendering. The scene draws what the model says, only when the model signals a change.
  It has no `_process`, and it never reads scene nodes or polls modules.
- **Finding the context.** A widget's exported `context_path`, or else the nearest ancestor `HudContext`
  (`HudContext.find_for`). When the context already has what the widget reads, the widget binds in
  `_ready`. Otherwise it binds at the end of that frame, so a game that calls `bind()` in its own `_ready`
  (which runs after its children's) gets no warning.
- **Missing modules warn, never crash.** `HudContext.require(widget, modules)` warns once per widget and
  module, naming both and the `bind` key. The widget then draws what it can. Warnings are kept in
  `HudContext.warnings` for tests.
- **Look in the theme.** `HudContext` is a full-rect `Control` that ignores the mouse. Its `theme` (the
  neutral `hud_theme.tres` by default) styles every widget below it. Widgets set no theme of their own and
  only switch theme type variations (`HudWarningLabel`), so a theme swap changes the look and nothing else.
- **Clicks stay in the GUI.** A widget sets `mouse_filter = STOP` where it takes clicks. `SelectionManager`
  and `CommandManager` read their presses in `_unhandled_input` (#383), so a click over the GUI never reaches
  the world.

## Resource bar

`ResourceBarModel` follows the stock of `local_team` (`EconomyModule.stock_of_team`) through
`stock_changed`, and the team's population through `population_changed`. It reads the current values once
at bind.

- **Items.** The configured `resource_types` come first and show even at 0. Any other type the stock
  changes is added at the end. `EconomyModule` has no call that lists a stock's types, so the configured
  list is how a game shows a type before it has any.
- **Capacity.** The stock's per-type capacity is shown as `amount / capacity`. `set_stock_capacity` has no
  signal, so the bar reads the capacity again at the next stock change.
- **Population blocked.** On the production channel, `PRODUCTION_BLOCKED` marks a producer as held. Its
  `PRODUCTION_STARTED`, `PRODUCTION_COMPLETED`, or a `PRODUCTION_CANCELLED` with `index` 0 (#412 added the
  event) releases it. A `ProductionComponent` freed while its head item is held (the building is destroyed)
  sends that `PRODUCTION_CANCELLED` itself, so a lost building never leaves the highlight on. While any
  producer is held, the population item uses `HudWarningLabel`. With `team_of` set, only the local team's
  producers count.
- **Population number.** `used / capacity`, where `used` is everything taken: the units that exist plus the
  population production reserved for units in training (`PopulationModule.used()` already includes
  `reserved()`). So the bar never reads as having room while it is highlighted. The tooltip gives the split,
  e.g. "6 in use, 2 in training".

## Not here

The other widgets (#413 to #416), a finished art style, and the HUD demo (#416). The base-builder demo
shows the resource bar in 2D and 3D.
