# Gameplay events (C-04)

Modules talk through **event channels**, not through references to each other. An `EventChannel` is
a Resource asset. Save it as a `.tres`, assign it in the inspector to the node that emits and to the
nodes that listen, and the two sides never meet. There is one channel per domain, no global bus, and
no autoload.

## Envelope: `GameEvent`

`addons/cohors/core/events/game_event.gd`:

| Field | Type | Meaning |
|---|---|---|
| `name` | `StringName` | a `GameEvents` constant (or your own name) |
| `subject` | `int` (`EntityId`) | the entity the event is about, or `EntityId.INVALID` |
| `other` | `int` (`EntityId`) | a second entity (target, attacker), or `EntityId.INVALID` |
| `target` | `Variant` | a world position (`Vector2`/`Vector3`) or another target value |
| `payload` | `Dictionary` | event data; keys are strings |

`GameEvent.create(name, subject, other, target, payload)` builds one, and `validate()` returns `""`
or the reason it is malformed. Subclass `GameEvent` for typed fields, and override `validate()` to
add requirements; the base stays unchanged.

## Channel: `EventChannel`

`addons/cohors/core/events/event_channel.gd`:

- `subscribe(callable)` / `unsubscribe(callable)` are idempotent. A duplicate subscription returns
  `false` with a warning, and an event is never delivered twice.
- `emit(event)` validates first. A malformed event is rejected with an error and returns `false`.
  Otherwise the event goes to the code subscribers in order, then to the `event_emitted` signal for
  listeners wired in the editor. Delivery is synchronous.
- With `warn_without_listeners` on (the default), emitting with nobody listening warns.
- Subscriptions are runtime state, not saved with the Resource. A callable whose object was freed is
  dropped before every emit, so a channel never keeps a freed node alive.

```gdscript
@export var selection_events: EventChannel

func _ready() -> void:
    selection_events.subscribe(_on_selection_event)

func _on_selection_event(event: GameEvent) -> void:
    if event.name == GameEvents.SELECTION_CHANGED:
        print(event.payload["selected"])
```

## First events (`GameEvents`)

Use the constants; never write the names as raw strings.

| Catalog | Constant | Requires |
|---|---|---|
| E-01 | `ENTITY_SPAWNED`, `ENTITY_DESPAWNED` | valid `subject` |
| E-02 | `ENTITY_SELECTED`, `ENTITY_DESELECTED` | valid `subject` |
| E-02 | `SELECTION_CHANGED` | `payload.selected`: `Array` of `EntityId` (may be empty) |
| E-03 | `ORDER_ISSUED`, `ORDER_COMPLETED`, `ORDER_QUEUED`, `ORDER_STARTED`, `ORDER_CANCELLED` | valid `subject` (the recipient); the last three carry `payload.order_id`, `sequence` (M8-02, see [orders.md](orders.md)); CANCELLED adds `payload.reason` |
| E-06 | `PRODUCTION_QUEUED`, `PRODUCTION_STARTED`, `PRODUCTION_PROGRESS`, `PRODUCTION_COMPLETED`, `PRODUCTION_BLOCKED`, `PRODUCTION_CANCELLED` | valid `subject` (the producer); `payload.kind`; QUEUED `index`, PROGRESS `progress` (0..1), COMPLETED `scene`, `exit_position` (Vector2, INF when no free cell), `rally` (`kind`, `position`, `target`) (#344), or for a `request_item` item `scene` null and `item` (the key, also `kind`) (#444); BLOCKED: the head item waits for population (#343, see [production.md](production.md)); CANCELLED `index` (the item left the queue unfinished: `cancel()`, or the producer freed while its head item was held, #412) |
| E-05 | `POPULATION_CHANGED` | no subject; `payload.team`, `used`, `capacity`: `int` (from `PopulationModule.population_changed`, #343) |
| E-05 | `STOCK_CHANGED` | no subject; `payload.team` (`int`, -1 for a stock without a team), `type` (`String`), `amount` (`int`, the new amount), `delta` (`int`, signed, never 0); one per deposit or withdrawal that changes a stock (from `EconomyModule.stock_changed`, #406) |
| E-03 | `ORDER_EXECUTION_FAILED` | valid `subject`; `payload.reason`: `String`, `order_id`, `sequence`: an accepted order that could not be carried out (M8-02) |
| E-03 | `ORDER_FAILED` | `payload.reason`: `String`; `subject` is the first recipient when there is one |
| E-04 | `DAMAGE_APPLIED` | valid `subject` (the target); `payload.amount`: `int` health removed, plus `payload.overkill`, `payload.remaining`, `payload.damage_type` (`StringName`, `&""` when untyped) and `payload.kind` (`DamageableComponent.DamageSource`: `ATTACK`, `PROJECTILE`, `ABILITY`, `AREA`); `other` is the attacker |
| E-04 | `ENTITY_DESTROYED` | valid `subject`; `other` is the killer; `payload.damage_type` and `payload.kind` of the killing hit; sent once, after the `DAMAGE_APPLIED` that killed it (see [combat.md](combat.md)). For a downed entity (#455) it comes when it bleeds out or is finished off: `other` and the type and kind are those of the hit that put it down, plus `payload.downed` (`true`), `cause` (`"bled_out"`, `"finished"`, or `"component_removed"` when its `DownedComponent` was removed while down, #478) and `finished_by` (the finisher's EntityId or INVALID) |
| E-04 | `ENTITY_DOWNED`, `ENTITY_RESCUED` | valid `subject`; DOWNED by the hit that took a downed-capable entity's health to zero (`other` is the source; `payload.damage_type`, `kind`), instead of `ENTITY_DESTROYED`; RESCUED when the rescue was done (`other` is the first rescuer still working; `payload.health`: `int`) (#455, see [combat.md](combat.md#downed-state-and-rescue-455)) |
| E-04 | `DAMAGE_ABSORBED` | valid `subject` (the target); `payload.amount`, `layer`, `remaining`: `int` (what one absorption layer took, its key and its value after the hit), plus `payload.damage_type` and `payload.kind` of the hit (as for `DAMAGE_APPLIED`, #393); `other` is the attacker; one per layer a hit reached, before the `DAMAGE_APPLIED` of the same hit (#378, see [combat.md](combat.md#absorption-layers-shields-and-barriers-378)) |
| E-04 | `SHIELD_BROKEN`, `SHIELD_RESTORED` | valid `subject`; `payload.layer`: `int`; BROKEN once by the hit that took the layer to zero (`other` is the attacker; `payload.damage_type` and `payload.kind` of that hit, #393), RESTORED once when it regenerates above zero (#378) |
| E-04 | `MAX_HEALTH_CHANGED` | valid `subject`; `payload.max_health`, `current_health` (after), `previous_max_health`, `previous_health`: `int`; sent by `DamageableComponent.set_max_health` (or setting `max_health` after `_ready`) when the maximum or current health changed, never with `DAMAGE_APPLIED` (#445, see [combat.md](combat.md#rules)) |
| E-11 | `OWNERSHIP_CHANGED` | `subject` (the entity), `other` (the actor or `INVALID`); `payload.previous_owner`, `new_owner`, `tick`, `revision`: `int` (sent by `OwnershipService`, see [ownership.md](ownership.md)) |
| E-12 | `CONSOLE_COMMAND` | no subject; `payload.line`, `command`, `output`: `String`, `args`: `Array` of `String`, `ok`: `bool`; one per line the developer console runs, also a failed one (sent by `DevConsole`, see [dev-console.md](dev-console.md), #403) |
| E-10 | `MODULE_REGISTERED` | `payload.module`: `String` (sent by `ModuleRegistry`, see [modules.md](modules.md)) |
| E-10 | `MODULE_WARNING` | `payload.module`, `payload.message`: `String`; `payload.other` names the second module |

`GameEvents.DOMAINS` groups the events into the `entity`, `selection`, `orders`, `combat`, `framework`, and `debug`
domains, one channel each. Any other non-empty name is a custom event with no extra requirements. Selection (M1-08)
and commands (M1-09) start emitting these events in their tasks.

Tests: `tests/gdscript/test_event_channel.gd`.
