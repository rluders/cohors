# Base builder (M6-07)

| Scene | What it shows |
| --- | --- |
| `base_builder_2d.tscn` | place a building, harvest gold, queue a unit from the command card, see it produced and the HUD resource bar (gold, population), control group bar and production queue; units leave by a free exit cell and walk to the rally point (`Node2D` visuals) |
| `base_builder_3d.tscn` | the same with `Node3D` visuals; same script, same modules |

An example built **only from public modules**, not framework internals: `CollectableComponent` and an
`EconomyModule` stock (C-17, E-05), a `PopulationModule` (#343), `ProductionComponent` (C-18, E-06) and
`EventChannel` resources, plus an `UpgradeModule` over an `AttributeBridge` for research. The scene plays itself
(build, then keep one unit queued while gold lasts). Keys: **B** place the building, **Q** queue a unit (the
command card's hotkey, while the building is selected), **R** research plate armor, **K** remove a unit. A
worker moves 10 gold every 0.5 s from the mine into the stockpile; a unit costs 40 and takes 2 s. Cancelling a queued unit refunds its cost.

**Game data (#405).** The unit is the `footman` entry of a `Catalog` (`base_builder_catalog_2d.tres` and
`base_builder_catalog_3d.tres`: the same cost, time and population, a 2D or 3D scene). The building is a
`barracks` producer (`ProductionComponent.producer_kind`) with the stock attached (`use_economy`), so
`request_entry()` charges the entry's cost and a cancel puts it back; the demo holds no cost of its own.

**HUD (#412).** A `HudContext` bound to the economy, the population and the production channel holds a
`ResourceBar` (top right). It shows the team's **gold** and **population used/capacity** from `stock_changed`
and `population_changed`. The building provides 2 and each unit costs 1, so the third unit waits as
**population blocked** (queued, not refused) until **K** removes a unit; then it is produced. While it waits,
the bar highlights the population and the label says `population blocked`. The label keeps the rest of the
state (mine, queue, units, rally, fog, speed).

**Control groups and the production queue (#414).** The building, the mine and the footmen are entities of an
`EntityRegistry`; the building and the footmen carry a `SelectableComponent`, so a `SelectionManager` selects them
with a **box drag** (they have no colliders, so a single click selects nothing). A `ControlGroupBar` (bottom left)
shows the ten control groups: placing the building selects it and saves it as group **1**; select the footmen
and press **Ctrl+2** (or Ctrl+click slot 2) to save them, click a slot to recall it, double-click to centre the
camera on it. A footman removed with **K** leaves its group at once. A `ProductionQueue` (bottom right) shows the
selected building's queue: the footman's icon or name per item (click one to cancel it and get its gold back),
the progress of the one in training, `population blocked` while the third waits, and the rally. **Set rally**
starts a `CommandManager` move targeting: the next left click sets the rally, as a right-click does.

**Command card (#415).** While the building is selected (placing it selects it; group **1** brings it
back), the HUD's `describe_entity` names it a `barracks` producer. The `CommandCard` (bottom centre) shows
the catalog's **Footman** in its cell (`card_cell` (0, 0)) with its hotkey **Q**. A click or Q queues it through `request_entry()`. The tooltip gives the cost, population and time. While the button is
disabled it also says why: not enough gold, no population room (two footmen hold the building's 2), or a
full queue. The autoplay still queues through `queue_unit()`, so it reaches the population block as before.

**Rally and exit (#344).** The building rallies to the mine by default, an entity rally: each produced unit
walks there and harvests too. **Right-click** (the `command` action) on the ground sets a point rally, on the
mine the entity rally again; the rally is drawn with the waypoint marker (`RouteMarkers2D` / `RouteMarkers3D`).
A unit appears on the first free cell around the building's footprint that `ProductionComponent` finds through
the demo's placement adapter (`base_builder_world.gd`); the rocks east of the building block the nearest cells,
so the first unit steps out at the corner just past them.

**Developer console (#403).** The key left of 1 (backquote on a US keyboard) opens a `DevConsoleOverlay` with the framework's
commands over the demo's modules (`DevConsoleCommands`): `give gold 1000`, `pop 10`, `spawn footman [team]
[count]` at the cursor (next to the building when the mouse is off the ground), `finish` the unit in
production, `speed 4`, `pause`, `step [n]`, and `reveal` / `fog on|off` for the demo's `VisionManager` fog
(the label shows its state; the demo draws no fog overlay). The demo is the clock of `speed`, `pause` and
`step`, since it owns the fixed step. Every line is in the console's log and
reaches the debug channel as `CONSOLE_COMMAND`. Tab completes, Up/Down walk the history, `bind F5 give gold
100` binds a key.

**Research (#444).** **R** (and the autoplay, once the first unit is out) queues the `plate_armor` research in
the building's queue (`ProductionComponent.request_item`). When it completes, the demo submits it to an
`UpgradeModule`, which applies it in the same demo step: it pays 30 gold from the team stock and adds +2 armor (an
`AttributeBridge` attribute) to every footman, the living ones and each one produced afterwards
(`UpgradeModule.add_entity`). The label shows the research state. The mine holds 150 gold: the research and three
footmen, so the autoplay still reaches the population block.

See [docs/tutorials/genre-demos.md](../../../docs/tutorials/genre-demos.md).
