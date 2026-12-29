# Resource economy (C-17, M6-04)

Source: `godot/addons/cohors/dotnet/Economy/`. Tests: `tests/csharp/ResourceEconomyTest.cs`,
`tests/gdscript/test_collectable_component.gd`, `tests/gdscript/test_economy_global_classes.gd`.

## Resource node versus stockpile or wallet

| | Resource node (`ResourceEconomy`) | Stockpile / player wallet (`ResourceStock`) |
|---|---|---|
| What it is | World state: an entity with an `EntityId`, one resource type and an amount | What an owner already holds, per resource type |
| Operations | `Extract`, `Deplete`, `ExtractInto` | `Deposit`, `Withdraw` |
| Capacity | None; it only has what is left | Optional per-type capacity; deposits over it are refused |
| End state | Depletes at zero, emits `ResourceDepleted` once | Never "depletes"; withdrawing to zero is normal |
| Identity | Keyed by `EntityId` (Node or simulation entity) | Owned by a player, building or unit; no entity ID needed |

Amounts are integers. A collection never returns more than was requested, remains, or (for
`ExtractInto`) fits in the stock, and a node only loses what the stock accepted.

A stock's capacity can change during a match, for storage that grows when a warehouse is completed and shrinks
when it is destroyed: `ResourceStock.SetCapacity(capacity)`, or `set_stock_capacity(stock, capacity)` and
`stock_capacity(stock)` on `EconomyModule`. The stock and its handle stay the same. Shrinking below what a type
holds keeps the content (nothing is dropped); `Room` is then 0 and that type accepts no deposit until
withdrawals bring it under the capacity. A negative capacity is refused (`SetCapacity` throws,
`set_stock_capacity` returns false), as in the constructor; `ResourceStock.Unlimited` (2147483647) removes the limit.
A change of the value raises `ResourceStock.CapacityChanged(capacity)`, re-emitted by `EconomyModule` as
`stock_capacity_changed(stock, capacity)` whichever path changed it, so an interface shows the new limit at once
(#493); setting the same value, or a refused one, raises nothing. `team_of_stock(stock)` gives the stock's owner.

**Team stocks and change events (#406).** `EconomyModule.create_team_stock(team, capacity)` creates the one stock a
team owns and `stock_of_team(team)` returns its handle, so a game does not keep the handle itself; a second create
for the team (or a negative team) returns -1 and creates nothing, and `team_of_stock(stock)` gives the owner (-1 for
a stock created with `create_stock`). Every stock raises `ResourceStock.Changed(type, amount, delta)` once for each
deposit or withdrawal that changes an amount, whichever path made it (`deposit`, `withdraw`, `ExtractInto`, a
harvest drop-off); a refused or zero change, and a capacity change (which has its own signal), raise nothing. `EconomyModule` re-emits it as
`stock_changed(stock, type, amount, delta)`, and the host forwards that as E-05 `STOCK_CHANGED` (payload `team`,
`type`, `amount`, `delta`) on its economy channel, as the base-builder demo does.

## Contract

- `Extract(node, type, requested, collector)` returns the amount actually taken. Zero, negative, unknown and
  depleted requests return 0 and emit nothing. Each call mutates the node before it returns, so two
  collectors never receive the same unit.
- `ResourceCollected(Node, Type, Amount, Remaining, Collector)` is raised after the node changed.
  `ResourceDepleted(Node, Type)` follows it exactly once per type, when that entry reaches zero. An entry
  created at 0 never emits it.
- Works through the `EntityId`, not a scene node, so it does not require a `BaseEntity` owner.

## Resource sources and salvage (M11-03)

A node is a *source* with one resource entry; a source holds one or more `ResourceQuantity` entries and is
finite. Natural deposits and wreckage share one accounting path. Renewable and externally replenished
sources are not implemented yet.

- `AddSource(id, quantities)`; `AddSalvage(wreck, yield)` is the finite adapter and refuses a null yield or one
  with nothing positive in it. **Creating salvage is a host/game decision**: destroying an entity never
  registers a source, so nothing is minted without an explicit call. The yield is game data.
- `ExtractInto(source, type, stock, requested, collector, expectedRevision)` is the atomic extraction. The
  amount is limited by the source and by the stock's room, the source loses exactly what the stock accepted,
  and a full stock leaves the source untouched. `Extract(source, type, requested, collector)` takes without a stock.
  Both name the resource type; there is no "first type" shortcut.
- `Revision(id)` increases on every change; passing it as `expectedRevision` makes a stale extraction return 0.
- Depletion is per entry: `ResourceDepleted(Node, Type)` is raised once when that type reaches zero.
  `IsDepleted(id, type)` reads one entry, `IsDepleted(id)` is true when all are empty.
- `RemoveNode` drops the source silently; later extractions return 0. Concurrent collectors are served in
  call order, each seeing the result of the previous one.
- Task workflows (M8-01/M8-03) call `ExtractInto`; selecting a source is theirs. GDScript reaches this through
  `EconomyModule` (`add_source`, `add_salvage`, `extract`, `extract_into`, `revision`, `remaining_of`,
  `is_depleted_of`), a C# global class: `var economy := EconomyModule.new()` (#388).

## GDScript side

`CollectableComponent` keeps its `on_collected(amount)` / `on_depleted()` signals for one milestone and
delegates all arithmetic to `EconomyModule`. Assign `channel` to also emit `GameEvents.RESOURCE_COLLECTED`
(subject = node, other = collector, payload `resource_type`, `amount`, `remaining`) and
`GameEvents.RESOURCE_DEPLETED` (E-05). Call `use_economy()` to share one `EconomyModule` between nodes.
`ResourceEntity` creates a `CollectableComponent` when its scene has none.

## Harvesting (M8-03)

The gather-and-deliver loop is a consumer of this module, in `addons/cohors/dotnet/Gameplay/`:

| Piece | Role |
|---|---|
| `HarvestWorkflow` | One collector's loop: select a node, move, `ExtractInto` a finite cargo `ResourceStock`, move, deposit what the stock accepts, repeat. Game decisions behind `IHarvestPolicy`, movement behind `IHarvestHost`. |
| `HarvestTaskHandler` | `ITaskHandler` (C-23) that runs the workflow as a task: owner = collector, payload = packed node ID or -1. One workflow per collector, so the load stays with the collector across cancel, interruption and reassignment; `Forget` hands it to the game (no implicit refund). |
| `HarvestModel` | GDScript face: a `TaskSchedulerModel` handler object over an `EconomyModule`, with host and policy as GDScript objects and drop-offs resolved to stock handles; `harvest_event` signal. |

Task outcomes: `completed`, or failed with `no_node_available`, `node_unreachable`, `no_drop_off_available`,
`collector_lost`. The payload node is the first target only; later nodes come from `IHarvestPolicy.SelectNode`.
Tests: `tests/csharp/HarvestWorkflowTest.cs`, `tests/csharp/HarvestTaskHandlerTest.cs`,
`tests/gdscript/test_harvest_model.gd`. Demo: `demo/harvesting/`.

Out of scope here: worker unit classes, autonomous resource selection AI, UI and trading.
