# Production queues (C-18, M6-05)

A building holds an ordered queue of items. One item is in progress at a time; progress advances only when
time is handed to the queue. The module reports what happened (E-06) and never spawns anything: **the game
listens for `ProductionCompleted` and decides what to instantiate and where.** The module never
instantiates a scene.

## Pieces

| Piece | Where | Role |
|---|---|---|
| `ProductionQueue` | `addons/cohors/dotnet/Production/ProductionQueue.cs` | The rules: order, capacity, per-item duration, progress, cancel, completion. Plain C#. |
| `ProductionSystem` | `.../ProductionSystem.cs` | One queue per producer `EntityId`, all advanced by `Step()` once per simulation tick. For simulation entities. |
| `ProductionModel` | `.../ProductionModel.cs` | GDScript-facing handle on one queue; Godot signals `queued`, `started`, `progress`, `completed`. |
| `PopulationLedger` | `addons/cohors/dotnet/Economy/PopulationLedger.cs` | Population capacity per team (#343). Queues reserve from it when an item starts. |
| `PopulationModule` | `addons/cohors/dotnet/Economy/PopulationModule.cs` | GDScript face of the ledger (global class: `PopulationModule.new()`, #388); `population_changed(team, used, capacity)`. |
| `ProductionComponent` | `addons/cohors/features/construction/production_component.gd` | The Node path for buildings. Maps item handles to `PackedScene`s, emits GDScript signals and E-06 events. Replaces `QueueComponent` and `ConstructionManager` (ADR-027: deleted, no shim). |

Both paths run the same `ProductionQueue`, so a Node building and a simulation building follow the same rules.

`ProductionComponent.request_entry(entry)` queues a `CatalogEntry` with its own time, population and cost and,
after `use_economy(economy, stock)`, charges and refunds that stock itself; see [game-data.md](game-data.md) (#405).

`ProductionComponent.request_item(key, duration, cost, population)` queues an item that is not a scene (#444): a
research, an upgrade, any job named by a key of the game. It is the same queue item (the key is its `Kind`), so time,
progress, population, cancel and the E-06 events (`payload.kind` is the key; COMPLETED has `scene` null and `item`
the key) are the same. `production_queued`, `production_started`, `production_progress` and `production_blocked`
fire with a null scene (`get_item(index)` gives the key); completion and cancel fire `item_completed(key, paid)` and
`item_cancelled(key, refund)` instead of `production_completed` / `production_cancelled`, so a spawner never sees
them. `cost` is only reported for the refund, as with `request()`. After `use_economy(economy, stock)` a fifth
argument, `charge` (`{type: int amount}`), is taken from the stock when the item is queued (all or nothing, as for
`request_entry`), refunded on cancel by `cancel_refund_fraction` (the reported refund is then 0), given back in full
when the queue is dropped, and handed over on completion as `item_completed(key, paid)` (#480); `paid` is empty for
an item that charged nothing. `get_charge(index)` reads what an item in the queue was charged (an entry's cost or an
item's `charge`; empty when nothing was), so a HUD can preview the cancel refund (#414). `queue_reset` fires when the queue is dropped without a per-item
signal (`use_population()`, or the queue configured again), so a view of the queue reads it again. Research applies through `UpgradeModule.submit_paid(team, key, paid)` (charged when
queued) or `UpgradeModule.submit(team, key)` (pays when applied) on `item_completed`; see [upgrades.md](upgrades.md).

## Rules

- An item is `(Handle, Kind, DurationSeconds, Cost)`. `Handle` is an opaque key the caller owns (the component
  keeps the `PackedScene` under it). Duration is **per item**; a negative or non-finite duration or negative
  cost is rejected.
- `ProductionPolicy`: `MaxQueueSize` (default 5, the item in progress counts) and `CancelRefundFraction`
  (default 0). A full queue rejects the item, leaves the queue unchanged, and the caller warns.
- Events on one call, in order: `Queued`, then `Started` (or `Blocked`, see Population) if the queue was idle; on advance, per item touched
  `Progress`, `Completed`, then the next item's `Started`. Each fires once. Progress is strictly increasing,
  ends at exactly 1, and never exceeds it. Time left over after a completion carries into the next item.
  A zero-duration item completes on the next advance.
- Cancel (`index` 0 is the item in progress) refunds `floor(cost * CancelRefundFraction)`, so **nothing
  unless the policy says so**. The queue only reports the amount; the listener applies it to its economy
  (C-17). Cancelling the active item starts the next one from zero.

## Population (#343)

`PopulationLedger` holds, per team (an `int`, negative = neutral, refused), **capacity** = the sum of what its
entities `provide`, never above the ledger's hard maximum (200 by default, `SetHardMaximum`), and **used** = the
sum of what its entities `cost` plus what production has reserved. The host keeps it in step with the world:

- `Add(entity, team, provides, costs)` when a unit spawns or a building's **construction completes** (a site
  under construction provides nothing); `Remove(entity)` when it dies or is removed.
- When a provider dies, capacity drops and can fall below used. Nothing is killed; production only waits.
- `Changed` (`population_changed` on `PopulationModule`) fires once per call that changes a team's numbers.
  Forward it to a channel as `GameEvents.POPULATION_CHANGED` (payload `team`, `used`, `capacity`).

A queue built with a ledger and a team (`new ProductionQueue(producer, policy, sink, ledger, team)`,
`new ProductionSystem(step, sink, ledger)` + `Register(producer, policy, team)`, or
`ProductionComponent.use_population(module, team)`) uses `ProductionItem.Population`:

- **Checked when the item would start, not when queued.** A queue full of items that do not fit is fine.
- If the head item does not fit, the queue holds: `Status == PopulationBlocked`, one `Blocked` event
  (`production_blocked`, `PRODUCTION_BLOCKED`), the items stay, time does not count. Each `Advance` / `Step`
  retries; when it fits, `Started` fires and that advance's time counts.
- **Reserve on start, release on cancel.** Cancelling the item in progress releases its population;
  cancelling a blocked or waiting item releases nothing. `ProductionSystem.Unregister` and freeing a
  `ProductionComponent` drop the items and release.
- On completion the reservation is released **right before** `Completed`, so the listener that spawns the unit
  calls `Add` with its cost in the reservation's place, and the next item then checks the updated numbers.
- Population 0 never waits; without a ledger, `Population` is ignored.

## Time

- Simulation producers: the host that owns the tick calls `ProductionSystem.Step()` once per fixed step
  (progress advances by `StepSeconds`, never by a frame delta). Producers step in registration order.
- Node buildings: `ProductionComponent` advances from `_physics_process` by default, or from the simulation
  tick with `follow_simulation(driver)` (a fixed step per tick), never both. It does not use `_process`. With
  `auto_step` off neither path advances it; the host calls `advance(seconds)` (#387, see the website page
  `systems/fixed-tick`).

## Exit position and rally point (#344)

`ProductionComponent` still spawns nothing, but `production_completed(scene, exit, rally)` tells the spawner
where the unit goes, so a game does not reinvent it:

- **Exit.** The first free cell around the building's footprint. `footprint_size` (axis-aligned, centred on the
  owner), `exit_cell_size` and `exit_search_rings` describe the search; `placement_world` is the same adapter
  object `ConstructionBridge.configure()` takes (`query(outline) -> int`, 0 = free; see
  [construction.md](construction.md)). A world whose units need different exits (ground, air) also gives
  `query_exit(outline, scene) -> int`: when it has one, the search asks it instead of `query()`, with the
  finished item's scene (#504). During the search the finished item has already left the queue, so
  `get_scene(0)` is the next item, or null after the last one: the scene argument, not the queue, says what
  the exit is for. Rings are tried from the inside out; in a ring the cell nearest the rally
  position comes first (no rally: the +Y side's middle), ties in ring order, so the result is deterministic.
  Every cell blocked: `exit` is `Vector2.INF` and the spawner decides. No world: every cell counts as free.
  `find_exit_position(scene)` gives the same answer at any time (`scene` is passed to `query_exit()`, null
  when omitted).
- **Rally.** `get_rally()` is `{"kind", "position", "target"}`: `RALLY_NONE`, `RALLY_POINT` (a ground position)
  or `RALLY_ENTITY` (an `EntityId`, with the position it had when set). `set_rally_point`, `set_rally_target`,
  `clear_rally`; `rally_changed(rally)` fires on each change. The spawner moves the unit to a point, or
  follows / harvests / garrisons an entity target: that choice is the game's.
- **Input.** `CommandManager` already turns the `command` action (right-click) into MOVE (ground), FOLLOW (own
  entity) or ATTACK (other team) for the selection. A selected `BuildingEntity` forwards it to
  `ProductionComponent.apply_command()`: MOVE sets a point rally, FOLLOW/ATTACK an entity rally, STOP clears it.
- **Marker.** `RouteMarkers.set_rally(producer_id, production.rally_route())` holds the rally route;
  `RouteMarkers2D` / `RouteMarkers3D` draw it with the waypoint marker while the producer is selected.

Positions are on the ground plane in the owner's space: `(x, y)` of a `Node2D`, `(x, z)` of a `Node3D`.

## Events (E-06)

`GameEvents.PRODUCTION_QUEUED/STARTED/PROGRESS/COMPLETED/BLOCKED/CANCELLED`, subject = the producer's `EntityId`
(see [events.md](events.md)). `ProductionComponent` emits them to its optional `channel` while the building
has an `EntityId`. `PRODUCTION_COMPLETED` carries `scene`, `exit_position` and `rally` (a copy of `get_rally()`);
`PRODUCTION_CANCELLED` carries the cancelled item's `index` (#412); a component freed while its head item is
held for population sends one for that item (index 0), with the EntityId it was configured with.

## Not here

Build placement, construction sites, worker assignment, unit movement to the rally, tech trees, UI. Prerequisites are checked by the caller through the generic
`IRequirementGate` (see [requirements.md](requirements.md)) before it enqueues. The economy and
demo (M6-04, M6-07) consume this module through the events and `CancelResult.RefundAmount`.

Tests: `tests/csharp/ProductionQueueTest.cs`, `tests/csharp/PopulationLedgerTest.cs`,
`tests/gdscript/test_production_component.gd` (queue, population, exit cells, rally),
`tests/gdscript/test_production_rally.gd` (right-click through `CommandManager`, the rally marker) and the
base-builder cases in `tests/gdscript/test_genre_demos.gd` (population counter, exit cell, rally).
