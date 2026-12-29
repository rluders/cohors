# HUD kit (#401)

The HUD kit is a set of unstyled, data-bound `Control` scenes under `godot/addons/cohors/ui/` that a game
themes. #412 sets the structure every piece follows and ships the first one, the resource bar; #413 adds
the selection panel. The control groups and production queue (#414), command card (#415) and minimap frame
(#416) follow the same rules.

Code: `ui/hud_context.gd` (`HudContext`), `ui/resource_bar/` (`ResourceBarModel`, `ResourceBar`,
`resource_bar.tscn`, `resource_bar_item.tscn`), `ui/selection_panel/` (`SelectionPanelModel`,
`SelectionPanel`, `selection_panel.tscn`, `selection_card.tscn`), `ui/theme/hud_theme.tres`. Tests:
`godot/tests/gdscript/test_hud_context.gd`, `test_resource_bar.gd`, `test_selection_panel.gd`, the
base-builder acceptance in `test_genre_demos.gd` and the combat demo's in `test_combat_demo.gd`. User guide: [website/content/docs/systems/hud.mdx](../website/content/docs/systems/hud.mdx).

## The structure every widget follows

- **One context.** A `HudContext` holds the modules the HUD reads: `selection` (`SelectionManager`),
  `commands` (`CommandManager`), `economy` (`EconomyModule`), `population` (`PopulationModule`), `abilities`
  (`AbilityRuntimeBridge`), the `selection`, `orders`, `combat`, `economy` and `production` channels, the
  `local_team`, the `catalog` (#405, names and icons), and optional `team_of(entity_id) -> int` and
  `kind_of(entity_id) -> StringName` callables. The nodes and channels are exports. The C#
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
`stock_changed` and `stock_capacity_changed`, and the team's population through `population_changed`. It reads the current values once
at bind.

- **Items.** The configured `resource_types` come first and show even at 0. Any other type the stock
  changes is added at the end. `EconomyModule` has no call that lists a stock's types, so the configured
  list is how a game shows a type before it has any.
- **Capacity.** The stock's per-type capacity is shown as `amount / capacity`. It follows
  `stock_capacity_changed` (#493), so a new storage limit (a Depot finished) shows at once, before any delivery;
  an unlimited stock shows the amount alone.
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

## Selection panel

`SelectionPanelModel` needs the context's `selection` and `combat_channel`; `orders_channel` is optional.

- **Layouts.** `EMPTY` (the panel hides), `SINGLE` (one unit: name, icon, health and shield bars, stance,
  order, current target), `MULTI` (one card per unit, grouped by kind: kinds in the order the selection first
  lists them, units in selection order) and, past `max_cards`, `GROUPED` (one card per kind with its count;
  the units of kinds that do not fit are counted in `get_hidden_count()`, drawn as `+N`: one left-out kind
  of two archers reads `+2`).
- **Units.** Node entities resolved through the selection's `EntityRegistry`. Health from the
  `DamageableComponent`, the shield from the `ShieldComponent`, the stance and the self-picked target
  (`target_acquired`, and `stance_changed`, #540 review) from the `AttackComponent`. Health and shield are read again on the unit's E-04 events
  (damage, absorption, shield broken or restored, max health, downed, rescued). Repair and the gradual
  regeneration of a shield have no event, so they show at the next event or selection change (units kept
  across a selection change are read again); a broken shield coming back sends `SHIELD_RESTORED`. A simulated unit (no Node) shows its
  kind only.
- **Kinds.** `kind_of(id)`, else the id of the catalog entry whose `scene` made the unit (matched on
  `scene_file_path`), else that scene file's name, else `unit`. Names and icons come from the catalog entry.
  `CatalogEntry` has no reverse lookup from an entity, which is why the context carries `kind_of`.
- **Orders.** `ORDER_ISSUED` (`payload.command`, `payload.recipients`, `other` as the target) sets the order;
  `ORDER_COMPLETED`, `ORDER_CANCELLED` and `ORDER_EXECUTION_FAILED` end it. The simulation cancels the running
  order after the replacement's `ORDER_ISSUED`, so the end of the order that was running (its `ORDER_STARTED`
  `order_id`) when a newer one was issued is ignored. Orders are kept for every unit of the local team when
  `team_of` is bound (every team on the channel otherwise), not only the shown ones, so a unit selected later shows the order it was given before. Node
  units emit no completion today (only the simulation does), so their order reads as the last one given.
- **Entities that leave.** `ENTITY_DESTROYED` drops the unit's card, its `target_acquired` connection and its
  order, and clears it as anyone's target; it stays out while the selection still lists it (a wreck that stays
  in the tree). A freed or despawned unit leaves through `selection_changed` (the `SelectionManager` watches
  `tree_exiting`), and its order goes with a one-shot `tree_exiting` watcher. A target (of an order or picked by
  a shown unit) is watched the same way, selected or not, so the card redraws when it leaves; the watcher goes
  when nothing refers to it any more and on `release()`.
- **Clicks.** `press_card(index, shift, ctrl)` only calls `SelectionManager.select_ids`: a card selects its
  unit (a grouped card its kind), Shift removes the card's units, Ctrl selects the card's kind. The widget sends
  a left press from the card's `gui_input`, or the single-unit view's as card 0, with Cmd counted as Ctrl.
- **Theme.** Cards use `HudCard` and `HudCardLabel`, bars `HudHealthBar` and `HudShieldBar`.

## Not here

The other widgets (#414 to #416), a finished art style, and the HUD demo (#416). The base-builder demo
shows the resource bar in 2D and 3D; the combat demo shows the selection panel in 2D and 3D.
