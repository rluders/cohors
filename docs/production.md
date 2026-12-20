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
| `ProductionModel` | `.../ProductionModel.cs` | GDScript-facing handle on one queue; Godot signals `Queued/Started/Progress/Completed`. |
| `ProductionComponent` | `addons/cohors/features/construction/production_component.gd` | The Node path for buildings. Maps item handles to `PackedScene`s, emits GDScript signals and E-06 events. Replaces `QueueComponent` and `ConstructionManager` (ADR-027: deleted, no shim). |

Both paths run the same `ProductionQueue`, so a Node building and a simulation building follow the same rules.

## Rules

- An item is `(Handle, Kind, DurationSeconds, Cost)`. `Handle` is an opaque key the caller owns (the component
  keeps the `PackedScene` under it). Duration is **per item**; a negative or non-finite duration or negative
  cost is rejected.
- `ProductionPolicy`: `MaxQueueSize` (default 5, the item in progress counts) and `CancelRefundFraction`
  (default 0). A full queue rejects the item, leaves the queue unchanged, and the caller warns.
- Events on one call, in order: `Queued`, then `Started` if the queue was idle; on advance, per item touched
  `Progress`, `Completed`, then the next item's `Started`. Each fires once. Progress is strictly increasing,
  ends at exactly 1, and never exceeds it. Time left over after a completion carries into the next item.
  A zero-duration item completes on the next advance.
- Cancel (`index` 0 is the item in progress) refunds `floor(cost * CancelRefundFraction)`, so **nothing
  unless the policy says so**. The queue only reports the amount; the listener applies it to its economy
  (C-17). Cancelling the active item starts the next one from zero.

## Time

- Simulation producers: the host that owns the tick calls `ProductionSystem.Step()` once per fixed step
  (progress advances by `StepSeconds`, never by a frame delta). Producers step in registration order.
- Node buildings: `ProductionComponent` advances from `_physics_process` by default, or from the simulation
  tick with `follow_simulation(driver)` (a fixed step per tick). It does not use `_process`.

## Events (E-06)

`GameEvents.PRODUCTION_QUEUED/STARTED/PROGRESS/COMPLETED`, subject = the producer's `EntityId`
(see [events.md](events.md)). `ProductionComponent` emits them to its optional `channel` while the building
has an `EntityId`.

## Not here

Build placement, construction sites, worker assignment, tech trees, UI. Prerequisites are checked by the caller through the generic
`IRequirementGate` (see [requirements.md](requirements.md)) before it enqueues. The economy and
demo (M6-04, M6-07) consume this module through the events and `CancelResult.RefundAmount`.

Tests: `tests/csharp/ProductionQueueTest.cs`, `tests/gdscript/test_production_component.gd`.
