# Commands (C-06)

Input creates a `Command`. A per-team `CommandQueue` keeps commands in order, a `CommandValidator`
accepts or rejects each one, and dispatch hands it to the recorded recipients by `EntityId`. There is
no `call_group` and no selection group.

## `Command`

`addons/cohors/features/command/command.gd`, a Resource:

| Field | Meaning |
|---|---|
| `type` | `Command.MOVE`, `Command.ATTACK`, `Command.FOLLOW`, `Command.STOP`, `Command.ATTACK_MOVE` or `Command.HOLD` (#340) |
| `policy` | how a MOVE, ATTACK_MOVE or HOLD (`Command.QUEUEABLE`) meets the recipients' queued orders: `POLICY_REPLACE` (default), `POLICY_APPEND`, `POLICY_INTERRUPT` (see [orders.md](orders.md)) |
| `team` | the issuing team |
| `recipients` | recipient IDs in selection order, captured when the command is built |
| `target_id` | the target entity (ATTACK, FOLLOW), or `EntityId.INVALID` |
| `target_position` | the world point (MOVE, ATTACK_MOVE): `Vector3` in 3D, `Vector2` in 2D |
| `payload`, `issuer` | command data and who issued it |
| `sequence` | enqueue order, stamped by the queue |

## `CommandQueue`

`enqueue`, `enqueue_batch`, `peek`, `size`, `command_count`, `clear`, and
`drain_valid(validator, view, on_rejected)`. Commands leave in enqueue order. `capacity` limits
entries: a single command is one entry, and a batch (`enqueue_batch`, the per-slot orders of one
formation order) is one entry however many commands it holds, so a 1,000-unit group order fits in one
place. Each command of a batch keeps its own `sequence` and is validated on its own. A full queue
refuses a command or a whole batch, and the manager reports each refused command as `ORDER_FAILED`
with reason `queue_full`.

## `CommandValidator`

`validate(command, view)` returns `""` or a reason code. It reads the world only through an
`EntityRegistryView` (`EntityRegistry.view()`), which has lookups and no mutation. The built-in
checks:

| Reason | When |
|---|---|
| `unknown_type` | the type is not one of `Command.TYPES`; also the result of a click on nothing |
| `no_recipients` | the order has no recipients |
| `recipient_missing` / `recipient_not_owned` | a recipient is dead or stale, or belongs to another team |
| `target_missing` | the ATTACK/FOLLOW target is dead or stale |
| `invalid_target_kind` | MOVE or ATTACK_MOVE without a position; ATTACK on a friend; FOLLOW on an enemy |
| `out_of_bounds` | the MOVE or ATTACK_MOVE point is outside `map_bounds` (ground plane; empty means unbounded) |
| `unsupported_for_simulated` | a simulated unit got an ATTACK or FOLLOW (`CommandValidator.SIMULATED_TYPES` are MOVE, STOP, ATTACK_MOVE and HOLD) |

Subclass it for game rules and call `super.validate()` first.

## `CommandManager`

- **Picking:** it picks once, when the `command` action is pressed (`issue_at`). It never raycasts
  while the mouse is still.
- **Building:** a surface hit gives MOVE, another team's entity gives ATTACK, and an own entity gives
  FOLLOW. The recipients are the current selection, which the manager learns from `SELECTION_CHANGED`
  on `selection_events`.
- **Formations:** with a `formation` layout, a MOVE for two or more units is split into one MOVE per
  formation slot, each with exactly one recipient (`build_formation_commands`, M3-07; see
  [formation.md](formation.md#formation-orders-through-the-command-queue)). They are queued as one
  batch (`enqueue_batch`), so the group order takes one queue place. A layout that yields no slot
  queues nothing and reports `ORDER_FAILED` (`no_formation_slots`, or the validator's reason).
  `issue_at` returns every command it queued.
- **Dispatch** (each frame while the queue is not empty):
  - accepted commands emit `ORDER_ISSUED` on `order_events`;
  - each recorded recipient that is still alive and owned gets
    `_on_command_issued(type, target, context)`, where `target` is the position or the target entity
    and `context.payload` the command's payload when it has one
    (`UnitEntity` and `UnitEntity2D` move on MOVE and ATTACK_MOVE and stop on STOP and HOLD by default, #396;
    `BuildingEntity` and `BuildingEntity2D` set their rally point);
  - rejected commands emit `ORDER_FAILED` with the reason and are never dispatched.
- **Queued orders (M8-02):** MOVE carries a `policy` and `STOP` cancels the recipients' orders; both reach
  simulated units in the same batched call (one MOVE batch and one STOP batch per run, in queue order).
  The simulation owns the queues: [orders.md](orders.md).
- **Waypoints (#311):** holding the `queue_action` InputMap action (`queue_order`, Shift in this project)
  while pressing `command` issues the MOVE with `POLICY_APPEND` (`input_policy()`), so the point joins the
  end of each recipient's route; without it the MOVE replaces the route. Formation slot orders carry the
  same policy and, when appended, face from where the routes end (`route_end_facing`). See
  [orders.md](orders.md#waypoints-and-route-markers).
- **Attack-move and hold (#340):** holding `attack_move_action` (`attack_move`, A) while pressing `command`
  issues an ATTACK_MOVE to the picked point (`input_order_type()`), also on an entity; it takes formation
  slots and the queue policy like a MOVE, so Shift + A + right click appends an attack-move leg. Pressing
  `hold_action` (`hold_position`, H) issues a HOLD for the selection (`issue_hold(policy)`), appended with
  Shift held. Simulated units take both in the same one batch per dispatch as their MOVEs, one kind per row
  (`submit_move_orders(..., kinds)`); Node entities get `_on_command_issued("attack_move", position, context)`
  and `_on_command_issued("hold", null, context)`. What the orders do is in [orders.md](orders.md#attack-move-and-hold-position-340).
- **Targeting (#408):** `begin_targeting(order_type, payload := {})` lets a button start an order that needs a
  target (`TARGETED_TYPES`: MOVE, ATTACK_MOVE, ABILITY). While `is_targeting()`, the next `select` press that
  reaches the world (left click) issues it through `issue_hit` with the held modifiers' policy (Shift
  appends), the formation, the validator and the one batch per dispatch, so the simulation's command log
  gets the same rows as from A + right click and a replay is unchanged. A `command` press (right click),
  `cancel_targeting_action` (`ui_cancel`, Esc) or `cancel_targeting()` cancels; an empty selection cancels
  too. `targeting_changed(order_type)` reports the start and the end (`&""`). The input is read in
  `_unhandled_input`, so a click on a HUD control neither fires nor ends targeting (#383); the manager must
  come after the SelectionManager in the tree to take the click first. A click where nothing is pickable
  targets the ground point under the cursor (`Picking.screen_to_world`). `targeting_cursors` maps an order
  type to an `Input.CursorShape` or a `Texture2D` shown while targeting (the arrow comes back at the end).
  A texture's hotspot is its centre unless `targeting_cursor_hotspots` gives one; at the end it gives way
  to `default_cursor` (with `default_cursor_hotspot`), or the system arrow when that is null, because
  Godot cannot read back a game's own arrow. A game that manages its own cursor can leave
  `targeting_cursors` empty and follow `targeting_changed`.
- **Abilities (#408):** `Command.ABILITY` activates `payload.slot` of `payload.owner` (default: the first
  selected entity) at the clicked point (`payload.target_kind` `Command.ABILITY_TARGET_POINT`, the default)
  or entity (`ABILITY_TARGET_ENTITY`). It is validated (`invalid_ability` without a slot,
  `target_missing`, `invalid_target_kind`, `out_of_bounds`) and queued like any command, and dispatch
  submits it to `abilities` (an `AbilityRuntimeBridge`), whose rules decide the activation at its next tick.
  Without `abilities` it fails with `no_ability_runtime`.
- **Clearing:** the queue clears when the selection becomes empty or the team changes.

Tests: `tests/gdscript/test_command_queue.gd`, including an end-to-end move in the 3D sandbox;
`tests/gdscript/test_attack_move_and_hold.gd` for attack-move and hold; `tests/gdscript/test_command_targeting.gd`
for targeting, with real input events and a HUD button.
