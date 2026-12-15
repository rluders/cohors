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
| E-03 | `ORDER_ISSUED`, `ORDER_COMPLETED` | valid `subject` (the recipient) |
| E-03 | `ORDER_FAILED` | `payload.reason`: `String`; `subject` is the first recipient when there is one |
| E-10 | `MODULE_REGISTERED` | `payload.module`: `String` (sent by `ModuleRegistry`, see [modules.md](modules.md)) |
| E-10 | `MODULE_WARNING` | `payload.module`, `payload.message`: `String`; `payload.other` names the second module |

`GameEvents.DOMAINS` groups the events into the `entity`, `selection`, `orders`, and `framework`
domains, one channel each. Any other non-empty name is a custom event with no extra requirements. Selection (M1-08)
and commands (M1-09) start emitting these events in their tasks.

Tests: `tests/gdscript/test_event_channel.gd`.
