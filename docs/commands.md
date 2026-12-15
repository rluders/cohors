# Commands (C-06)

Input creates a `Command`. A per-team `CommandQueue` keeps commands in order, a `CommandValidator`
accepts or rejects each one, and dispatch hands it to the recorded recipients by `EntityId`. There is
no `call_group` and no selection group.

## `Command`

`addons/cohors/features/command/command.gd`, a Resource:

| Field | Meaning |
|---|---|
| `type` | `Command.MOVE`, `Command.ATTACK`, or `Command.FOLLOW` |
| `team` | the issuing team |
| `recipients` | recipient IDs in selection order, captured when the command is built |
| `target_id` | the target entity (ATTACK, FOLLOW), or `EntityId.INVALID` |
| `target_position` | the world point (MOVE): `Vector3` in 3D, `Vector2` in 2D |
| `payload`, `issuer` | command data and who issued it |
| `sequence` | enqueue order, stamped by the queue |

## `CommandQueue`

`enqueue`, `peek`, `size`, `clear`, and `drain_valid(validator, view, on_rejected)`. Commands leave in
enqueue order. A full queue (`capacity`) refuses a command, and the manager reports it as
`ORDER_FAILED` with reason `queue_full`.

## `CommandValidator`

`validate(command, view)` returns `""` or a reason code. It reads the world only through an
`EntityRegistryView` (`EntityRegistry.view()`), which has lookups and no mutation. The built-in
checks:

| Reason | When |
|---|---|
| `unknown_type` | the type is not one of the three; also the result of a click on nothing |
| `no_recipients` | the order has no recipients |
| `recipient_missing` / `recipient_not_owned` | a recipient is dead or stale, or belongs to another team |
| `target_missing` | the ATTACK/FOLLOW target is dead or stale |
| `invalid_target_kind` | MOVE without a position; ATTACK on a friend; FOLLOW on an enemy |
| `out_of_bounds` | the MOVE point is outside `map_bounds` (ground plane; empty means unbounded) |

Subclass it for game rules and call `super.validate()` first.

## `CommandManager`

- **Picking:** it picks once, when the `command` action is pressed (`issue_at`). It never raycasts
  while the mouse is still.
- **Building:** a surface hit gives MOVE, another team's entity gives ATTACK, and an own entity gives
  FOLLOW. The recipients are the current selection, which the manager learns from `SELECTION_CHANGED`
  on `selection_events`.
- **Dispatch** (each frame while the queue is not empty):
  - accepted commands emit `ORDER_ISSUED` on `order_events`;
  - each recorded recipient that is still alive and owned gets
    `_on_command_issued(type, target, context)`, where `target` is the position or the target entity;
  - rejected commands emit `ORDER_FAILED` with the reason and are never dispatched.
- **Clearing:** the queue clears when the selection becomes empty or the team changes.

Tests: `tests/gdscript/test_command_queue.gd`, including an end-to-end move in the 3D sandbox.
