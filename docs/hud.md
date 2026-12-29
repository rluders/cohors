# HUD kit (#401)

The HUD kit is a set of unstyled, data-bound `Control` scenes under `godot/addons/cohors/ui/` that a game
themes. #412 sets the structure every piece follows and ships the first one, the resource bar; #413 adds
the selection panel, #414 the control group bar and the production queue, and #415 the command card. The
minimap frame (#416) follows the same rules.

Code: `ui/hud_context.gd` (`HudContext`), `ui/resource_bar/` (`ResourceBarModel`, `ResourceBar`,
`resource_bar.tscn`, `resource_bar_item.tscn`), `ui/selection_panel/` (`SelectionPanelModel`,
`SelectionPanel`, `selection_panel.tscn`, `selection_card.tscn`), `ui/control_group_bar/` (`ControlGroupBarModel`,
`ControlGroupBar`, `control_group_bar.tscn`, `control_group_slot.tscn`), `ui/production_queue/`
(`ProductionQueueModel`, `ProductionQueue`, `production_queue.tscn`, `production_queue_item.tscn`),
`ui/command_card/` (`CommandCardModel`, `CommandCardButton`, `CommandCardOrder`, `CommandCard`,
`command_card.tscn`, `command_card_cell.tscn`), `ui/theme/hud_theme.tres`. Tests:
`godot/tests/gdscript/test_hud_context.gd`, `test_resource_bar.gd`, `test_selection_panel.gd`,
`test_control_group_bar.gd`, `test_production_queue.gd`, `test_command_card.gd`, the base-builder acceptance
in `test_genre_demos.gd` and the combat demo's in `test_combat_demo.gd`. User guide: [website/content/docs/systems/hud.mdx](../website/content/docs/systems/hud.mdx).

## The structure every widget follows

- **One context.** A `HudContext` holds the modules the HUD reads: `selection` (`SelectionManager`),
  `commands` (`CommandManager`), `economy` (`EconomyModule`), `population` (`PopulationModule`), `abilities`
  (`AbilityRuntimeBridge`), `requirements` (`RequirementModule`), the `selection`, `orders`, `combat`,
  `economy`, `production` and `entity` channels, the `local_team`, the `catalog` (#405, names and icons; a
  command card without its own catalog uses it), and four optional callables: `team_of(entity_id) -> int`,
  `kind_of(entity_id) -> StringName`, `describe_entity(entity_id) -> Dictionary` (`kind`, `orders`, `producer`:
  what the command card shows for an entity) and `requirement_context(team) -> Dictionary` (the
  `RequirementModule` context of a team). `kind_for(id, node)` is the kind the control group bar and the
  production queue show: `kind_of`, else the catalog entry whose scene made the node, else the scene's name;
  `kind_name(kind)` and `entry_for(kind)` read the catalog. The nodes and channels are exports. The C#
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

## Control group bar (#414)

`ControlGroupBarModel` follows `SelectionManager.control_groups_changed(digit)` (#407) and nothing else. It
reads the ten groups once at bind, then reads one group again (`get_control_group`) each time its signal
fires. That covers a save or clear, a Node member leaving the tree (died, despawned, freed), a member that
changed team, a member destroyed while its Node stays in the tree (the SelectionManager's `combat_events`
ENTITY_DESTROYED; a member whose `DamageableComponent` is not alive is never live either, #541 review), and a
simulated unit pruned on a read. A read can prune and signal again; the model skips that
nested signal for the digit it is reading. It keeps counts and kinds per digit, never a connection per member,
so a member that goes away leaves nothing to release.

- **Kind.** The kind most members have (`HudContext.kind_for`); a tie goes to the kind the group lists first.
  The icon is that kind's catalog entry icon. Without one, the slot's `Kind` label shows the kind name in its
  place, cut with an ellipsis to fit; `Count` holds only the number, so neither leaves the slot (#541 review).
- **Clicks.** A click calls `recall_control_group`, a double click `center_on_control_group` (the first click
  of the pair already recalled), and Ctrl+click `save_control_group`. The bar only calls the SelectionManager.
- **Slots.** Ten `slot_scene` instances in keyboard order (1 to 9, then 0), `HudSlot` or `HudSlotEmpty`;
  `hide_empty` hides the empty ones.

## Production queue (#414)

`ProductionQueueModel` shows the first entity of the selection whose `Components` hold a
`ProductionComponent`. It connects to that component's own signals while it shows it, and only to that one:

- `production_queued`, `production_started`, `production_completed`, `production_cancelled`,
  `item_completed`, `item_cancelled`, `queue_reset` (the queue dropped by `use_population`) read the queue again (`get_count`, `get_entry`, `get_item`,
  `get_scene`, `get_progress`, `is_population_blocked`); `production_progress` sets the head's progress;
  `production_blocked` marks it held (#343); `rally_changed` the rally (#344).
- **Leaving.** The component's `tree_exiting` (the building was destroyed, despawned or freed; children leave
  with it) and `ENTITY_DESTROYED` of the producer on the context's `combat_channel` (a building that stays in
  the tree while it dies) both disconnect every signal at once. This is the #491 lesson: the resource bar's
  highlight stayed on after its producer was destroyed. A producer whose `DamageableComponent` is no longer
  alive is skipped when the model looks for one (at bind, on every selection change, and right after the shown
  producer's `ENTITY_DESTROYED`), so a wreck that stays selected is never shown again and the next selected
  producer shows at once.
- **Items.** A `request_entry` item is its entry; a `request_item` key is the catalog entry of that id when
  there is one, else the key; a `request` scene is the entry that makes it (matched by
  the resource, so a scene built in memory counts), else the scene's name.
- **Cancel.** A click calls `ProductionComponent.cancel(index)` and returns what it reports: 0 for an item it
  charged (it already refunded the stock), the policy refund for an uncharged one, -1 for no item. The tooltip
  says what the cancel gives back to the stock: floor(amount * `cancel_refund_fraction`) per type of what the
  queue charged for the item (`ProductionComponent.get_charge`: an entry's cost or a `request_item` charge).
- **Rally.** The button calls `CommandManager.begin_targeting(Command.MOVE)` (#408): the next world click is a
  MOVE for the selection, which reaches the producer's `_on_command_issued` (`BuildingEntity` forwards it to
  `apply_command`, a point rally). It is disabled while the context has no `commands`. A MOVE goes to the whole
  selection, so with units selected too they move as well.
- **Names.** An item without an icon shows its name on up to two wrapped lines, ending in an ellipsis when it
  is longer, so the name stays inside the item (#541 review).
- **Per frame.** Items are pooled: a queue that shrinks hides the extra items, so a cancel and a new request
  create no node. A progress step only sets the bar's value.

## Command card

`CommandCardModel` builds a fixed grid (`columns` x `rows`, 5 x 3 by default) of `CommandCardButton`s for
the selection that `SELECTION_CHANGED` on the selection channel reports.

- **Sources.** Orders come from `CommandCardOrder` resources (`CommandCardOrder.defaults()`: Move M, Stop S,
  Hold H, Attack-move A on the top row). The card shows an order when every selected entity lists it in
  `describe_entity`'s `orders`. Patrol is not an order type yet, so it has no button. Abilities come from
  `AbilityRuntimeBridge.get_slots`, one button per ability id. Passive slots get no button. Production comes
  from the `Catalog` entries (unit, building, upgrade) whose `producer_kinds` list the selected producer's
  `producer_kind`. A producer with an empty `producer_kind` shows no item, although `request_entry` accepts
  any entry from it.
- **Mixed selections.** Entities are grouped by `describe_entity`'s `kind`. The card shows what all of them
  share: the orders every entity takes, and the production items every selected producer makes (only when
  every selected entity is a producer). It adds the abilities of the **leading kind**: the most numerous
  kind, or, on a tie, the kind of the entity selected first. An ability is cast by the first entity of that
  kind, in selection order, whose slot is ready and who is not casting, else by one not casting with the
  least cooldown left. Its cooldown and charges are that entity's. Entity- and point-targeted abilities need
  `commands` to aim; without it they get no button.
- **Cells and hotkeys.** They come from `CommandCardOrder.cell` / `hotkey` and from `CatalogEntry.card_cell`
  / `hotkey`. An ability takes them from the `ABILITY` entry with its id. A button with no cell goes to the
  first free cell scanning from its source's home row (orders 0, abilities 1, production 2), wrapping. So
  does a button whose cell is outside the grid or taken. A button with no free cell is left out. Shared
  hotkeys, taken cells and left-out buttons are conflicts: `get_conflicts()` lists them, and each warns once.
  A key presses the first button that has it. `Catalog.get_warnings()` (so `CohorsValidation`) reports two
  entries of one producer kind with the same hotkey or cell.
- **Disabled reasons.** For production, the first that fails, in this order:
  - a requirement: `RequirementModule.check(entry id, requirement_context(local_team))`, with
    `explain()`'s failures as text, e.g. "Requires Forge";
  - resources: the producer's `can_pay`, e.g. "Not enough gold: 40 needed, 10 in stock";
  - population: the entry's population is more than capacity minus used, units in training included;
  - a full queue on every selected producer.

  An ability is disabled while its caster is casting ("Casting"), while it cools down or has no charge left.
  Orders are always enabled.
  `CommandCardButton.get_tooltip()` shows the name and hotkey, the cost, population and time, the charges,
  and the reason.
- **Acting.** Move, Attack-move, and an ability aimed at an entity or a point call
  `CommandManager.begin_targeting` (the ability with payload `slot`, `target_kind`, `owner`). Stop calls
  `issue_stop()` (new in #415, beside `issue_hold`). Hold calls `issue_hold(input_policy())`, so Shift
  appends. An untargeted ability calls `AbilityRuntimeBridge.submit`. A production item queues on the
  selected producer with the fewest items: `request_entry()` for a unit or building, or
  `request_item(id, time, total cost, population, cost)` for an upgrade. The upgrade is charged when it is
  queued, and `item_completed` hands the charge over as `paid`.
- **Updates.** The card is rebuilt on `SELECTION_CHANGED`, and when a selected entity is destroyed
  (`ENTITY_DESTROYED` on the combat channel), despawned (`ENTITY_DESPAWNED` on the entity channel), or its
  producer leaves the tree. Enabled states follow `stock_changed`, `population_changed` and the selected
  producers' queue signals. Cooldowns and charges follow `AbilityRuntimeBridge.ticked`, a signal #415 added,
  emitted after each `tick()`. `get_slots` now also returns `cooldown_ticks` and `max_charges`, which the
  sweep is computed from. Requirement contexts and ability grants have no signal, so a game calls
  `refresh()` when they change. `release()` disconnects everything, the producers included.
- **Requirements.** Only `selection_channel` is required. Without `commands` the card shows no order and no
  targeted ability, and warns once when the selection takes an order. A HUD that only shows production (the
  base builder) needs no CommandManager.
- **Widget.** `CommandCard` keeps one `cell_scene` instance per cell: a `Button` with `Cooldown`
  (`ProgressBar`), `Hotkey` and `Charges`. A cell without a button keeps its place with the button hidden. It
  redraws the cell whose button changed and has no `_process`. A click presses the button. A key that no
  focused control took (`_shortcut_input`, Ctrl, Alt and Meta excluded) presses the button with that hotkey.
  The look is in the theme type variations `HudCommandButton`, `HudCooldownBar` and `HudHotkeyLabel`.

The base-builder demo selects its building (Footman, Q). The combat demo shows the selected blue units' four
orders and, with Bravo's archers selected, the leader's bolt, which moved from `AbilityBridge` to `AbilityRuntimeBridge` for this. A CommandManager and
an EntityRegistry carry the card's orders to the demo's units.

## Not here

The minimap frame (#416), a finished art style, and the HUD demo (#416). The base-builder demo
shows the resource bar, the control group bar, the production queue and the command card in 2D and 3D; the
combat demo shows the selection panel and the command card in 2D and 3D. The base-builder hosts are registered with an `EntityRegistry` and carry a
`SelectableComponent`, so a `SelectionManager` box-selects them (they have no colliders, so a single click
selects nothing), and a `CommandManager` takes the rally button's targeting click.
