# Queued and interruptible orders (M8-02)

Three responsibilities stay apart:

| Layer | Owns | Lives in |
|---|---|---|
| **Command** (request) | one order from a team to recipient IDs, validated at ingress; transient | `Command`, `CommandQueue`, `CommandManager` ([commands.md](commands.md)) |
| **Order** (intent) | the persistent current and pending orders of one unit | `OrderQueue` in `SimulationWorld` (`dotnet/Simulation/World/SimOrders.cs`) |
| **Execution** | carrying the active order out | the movement executor of the world; task adapters (#214) later |

There is no second command bus. A `Command` is accepted, then each recipient's order is inserted into that
unit's queue when the world applies the batch.

## Why the queue is entity state, not a component or the command queue

- **Entity state in the world (chosen).** Orders are simulation state: they change only at tick boundaries,
  in command order, with the unit slot. No extra lookup, no per-frame sync, replay and the command log cover
  them. Cost: Node entities do not get a queue (they keep `_on_command_issued`, which receives the policy in
  `context.policy`).
- Dedicated component keyed by `EntityId`: a second store to keep in step with despawn and snapshots, and a
  dictionary lookup per order per tick, for no semantic gain at this size.
- Persistent `CommandQueue`: it is per team and drains each dispatch; making it persistent would turn the
  ingress into the executor.

The queue is allocated on a unit's first order, so idle units pay one null reference.

## Policies

`OrderPolicy` on a MOVE (`Command.policy`, `SimCommand.Policy`, one entry per row of `submit_move_orders`):

| Policy | Active order | Pending orders | New order |
|---|---|---|---|
| `Replace` (default) | cancelled (`replaced`) | all cancelled (`replaced`) | becomes active |
| `Append` | unchanged | unchanged | joins the tail; active at once when the unit is idle |
| `Interrupt` | cancelled (`interrupted`) | kept, behind the new order | becomes active |
| Stop (`Command.STOP`, `SimCommand.Stop`) | cancelled (`stopped`) | all cancelled (`stopped`) | none; the unit decelerates |

Replace is the default, so every existing immediate MOVE keeps its behaviour. There is no resume stack:
an interrupted order is gone.

## Lifecycle and queue advance

`Queued` -> `Active` -> `Completed` | `Failed` | `Cancelled`. Only the active order advances.

- **Completed:** the unit arrived (path consumed). The next pending order starts.
- **Failed** (`unroutable`: no path or over the search budget): by `SimulationConfig.OrderFailure`:
  `SkipFailed` (default) starts the next pending order; `StopQueue` cancels the rest (`queue_stopped`).
- **Stale recipient or invalid order:** rejected before insertion (`RejectedCommands`, a `Rejected` event);
  other recipients of the same command are unaffected.
- **Queue full:** `SimulationConfig.MaxQueuedOrders` (default 8) pending orders per unit. An `Append` past
  it is rejected whole (`queue_full`); nothing already queued is dropped.
- **Despawn:** the world has no unit removal yet; when it does, the queue dies with the slot and no events
  are owed.

A next order starts in the step that ends the previous one and is planned in the following step. Wander
draws its point from the world RNG when it starts, so the draw order follows command and queue order.

## Waypoints and route markers

Player input (#311): `CommandManager` reads the `queue_order` InputMap action (Shift in `project.godot`;
`CommandManager.queue_action` names it). A `command` press with it held issues the MOVE with `Append`, so the
point becomes the next waypoint of every selected unit; a plain press (MOVE, ATTACK, FOLLOW) is `Replace`
and the whole route goes. A formation group order keeps one slot per unit when appended, and its facing is
taken from the centroid of where the routes end (the last order target of each unit), not from where the
units stand. The cap is the world's queue capacity above: past it the append is refused with `ORDER_FAILED`
(`queue_full`) for that unit, and its route is unchanged.

An appended segment is not path-checked when it is queued: like every order, it is planned when it starts,
from where the unit is then (the previous waypoint, when it got there), and an unroutable one fails
(`unroutable`) and the queue moves on.

`RouteMarkers` (`features/command/route_markers.gd`) builds the routes of the selected units from
`get_orders(id)`: from the unit's position through each order target, numbered from 1 (the active order).
Each waypoint keeps its order kind (`kinds`); the presenters draw an attack-move leg (the segment to an
attack-move target and its marker) in `attack_move_line_color` / `attack_move_marker_color` (#340). A hold order
has no target and adds no waypoint.
`RouteMarkers2D` (one `_draw`) and `RouteMarkers3D` (one `ImmediateMesh` and pooled `Label3D` numbers) draw
it. They refresh on `SELECTION_CHANGED` and on `ORDER_QUEUED`, `ORDER_STARTED`, `ORDER_COMPLETED`,
`ORDER_EXECUTION_FAILED` and `ORDER_CANCELLED` of a selected unit, merged into one deferred refresh per frame.
Between refreshes the waypoints stay, but the units walk: while routes are shown, the presenters call
`update_starts()` every frame, one `get_positions` call for the drawn ids, so the first segment leaves from the
unit. `RouteMarkers2D` then redraws its routes; `RouteMarkers3D` keeps the first segments in a second
`ImmediateMesh` and rebuilds only that one. With nothing selected or no route shown, `_process` is off and
nothing is read. Only the first `max_routes` (64) selected units are read. The simulation demo (`demo/simulation/`) wires both: it
publishes the order events after each tick with `emit_order_events`.

## Attack-move and hold position (#340)

Two more order kinds, queued with the same policies as a Move (`SimCommand.AttackMove`, `SimCommand.Hold`;
`Command.ATTACK_MOVE`, `Command.HOLD`):

| Order | While active | Ends |
|---|---|---|
| `AttackMove` | walks to its target like a Move; `Engage` and `Resume` (below) take over its movement | completed on arrival, or failed (`unroutable`), like a Move |
| `Hold` | no movement: the unit decelerates where it stands; its target is unused and it adds no route marker | when the next order comes: Replace or Interrupt cancel it, an appended order completes it and starts (in the post-step, so the new order is planned the next step), Stop cancels it. Any order waiting behind it ends it, so a hold given with Interrupt over a route with pending orders lasts one step |

A queued Hold closes a route: Shift + H after some waypoints makes the unit hold where the route ends.

**Engagement.** Two world commands, not orders (no policy, no order ID), suspend and continue an active
`AttackMove`:

- `Engage(recipients, approach)`: the unit walks to `approach` (the enemy to chase, or its own position to stand
  and fire) and the order stays active; it does not complete or fail while engaged. A recipient without an active
  AttackMove is rejected (`not_attack_moving`).
- `Resume(recipients)`: the active AttackMove is planned again from where the unit stands, so the route goes on
  from there, not from where the unit left it. A unit that is not engaged is left alone.

A new active order (Replace, Interrupt, a queue advance) or a Stop drops the engagement. Both commands go through
`SubmitCommands`, so the command log records them (the format is unchanged: they are new kind values) and a
replay repeats the engagements without running acquisition. GDScript: `SimulationFacade.submit_engage_orders` and
`submit_resume_orders`.

**Who engages.** `AttackMoveDriver` (`dotnet/Combat/AttackMoveDriver.cs`) is the host side for simulated units:
each tick, after the world step and the host's refresh of the target table, it reads each tracked unit's active
order, sets its `UnitStanceState.OrderMode` (`AttackMove`, `Hold` or `None`), runs `TargetAcquisition.Update`, and
turns the attack-moving units' decisions into one batch: `Attack` engages at the unit's position, `Chase` at the
target (again when it moved more than `RepathDistance`, 1 by default), `Idle` while engaged resumes. It returns every
decision; firing is the host's (`AttackSystem` / `AttackBridge`), as for stances. The order modes are in
[combat.md](combat.md#attack-move-and-hold-orders-340). Node hosts own their movement and use
`TargetAcquisitionBridge.set_order_mode` the same way.

Tests: `tests/csharp/AttackMoveTest.cs` (the two orders and their queueing, engage and resume, the command log, the
order modes, the driver against a world, and a replay of a log with engagements), `tests/gdscript/test_attack_move_and_hold.gd`.

## Determinism

Commands apply in submission order, recipients in the order given, units advance in slot order. Order IDs
(from 1) and command sequences (the world-wide index of the submitted command) are assigned in that order.
`CommandLog` now carries the policy (format version 2). This is replay of one build, not a lockstep claim.

## Handoff to tasks

The queue names no executor and no task type. Starting an order is the hand-off: today the world turns a
Move or Wander into a path intent. A task adapter (#214, optional) subscribes to `Started` and
`Cancelled` events, assigns or cancels a task, and the world observes only the outcome it owns. The queue
never waits on a task.

## Inspection and events

- C#: `SimulationWorld.TryGetOrders(id, list)` (active first, then pending) and
  `DrainOrderEvents(list)`.
- GDScript: `SimulationFacade.get_orders(id)`, `drain_order_events()`, and
  `emit_order_events(channel)`, which publishes E-03 events with `payload.order_id`, `sequence`, `tick`:

| Order event | E-03 name | Notes |
|---|---|---|
| Queued | `ORDER_QUEUED` | accepted behind an active order |
| Started | `ORDER_STARTED` | became active |
| Completed | `ORDER_COMPLETED` | existing event, now sent for simulated units |
| Failed | `ORDER_EXECUTION_FAILED` | `payload.reason` (`unroutable`); an accepted order that could not run |
| Rejected | `ORDER_FAILED` (as at ingress: refused) | `payload.reason` (`queue_full`, `stale_recipient`, `invalid_order`) |
| Cancelled | `ORDER_CANCELLED` | `payload.reason` (`replaced`, `interrupted`, `stopped`, `queue_stopped`) |

`ORDER_ISSUED` and the ingress `ORDER_FAILED` of `CommandManager` are unchanged. The world keeps at most
`MaxBufferedOrderEvents` (65,536) undrained events; past it the oldest are dropped (the latest kept) and counted in `DroppedOrderEvents`.

## Limits

Move, Wander, AttackMove and Hold are orders; ATTACK and FOLLOW keep their feature boundaries (M6). Stop on a Node
entity is delivered as `_on_command_issued("stop", ...)`; the demo `soldier.gd` maps it to its `idle` transition, which ends the move. Queue overhead is measured below.

## Cost

`tests/csharp/OrderQueueBenchmarkTest.cs` (C# world only, no navigation, no native kernels, no rendering;
unit grid at 2-unit spacing; all units walk far away for the whole run; 20 warm-up and 120 measured ticks;
seed 1; one run on the shared 6-vCPU build VM, so timings are indicative, not a baseline). "pending" is the
number of appended orders per unit; 0 means no queue state beyond the active order.

| Units | Pending | Tick p95 (ms) | Tick mean (ms) | Allocated per tick |
|---|---|---|---|---|
| 1,000 | 0 | 0.888 | 0.879 | 72,504 B |
| 1,000 | 4 | 1.704 | 1.233 | 72,660 B |
| 5,000 | 0 | 6.677 | 4.782 | 360,504 B |
| 5,000 | 4 | 7.003 | 6.293 | 361,133 B |
| 10,000 | 0 | 10.676 | 9.833 | 720,504 B |
| 10,000 | 4 | 14.761 | 13.173 | 721,690 B |

Queued orders add well under 1% allocation per tick (the ~72 B per unit is the existing step). The time
difference between 0 and 4 pending is within this VM's run-to-run noise at 5k and visible at 10k; a
`docs/performance/baseline/` comparison on a quiet machine was not done.

Tests: `tests/csharp/OrderQueueTest.cs`, `tests/gdscript/test_order_queue.gd`, `tests/gdscript/test_route_markers.gd`.
