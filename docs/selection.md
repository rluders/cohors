# Selection (M1-08)

`SelectionManager` (`addons/cohors/features/selection/selection_manager.gd`) selects entities by
`EntityId` (C-01). It never keeps a list of nodes.

- **The selection** is an insertion-ordered set of IDs; order matters for command targeting. Read it
  with `get_selected_ids()` or `is_selected(id)`.
- **Picking:**
  - A click picks the entity under the cursor through the picking seam (C-03) and resolves it with
    the world's `EntityRegistry` (C-02), walking up from the collider.
  - A box selects the registry's live entities whose screen position is inside the rectangle.
  - Mouse input calls `select_at(screen_position)` and `select_in_rect(rect)`; code can call them,
    `select_ids(ids)`, or `clear_selection()` directly.
  - **Interface clicks (#383):** the `select` press is read in `_unhandled_input`, so a press a control
    handled (a HUD button, a panel) starts nothing and the selection stays. After a press on the world,
    `_input` reads the pointer motion and the release before the interface does: the box follows the
    pointer over controls, and the release ends the drag over a control or outside the window.
- **Filtering:** an ID is kept only when it resolves to a live entity whose own `team` equals the
  manager's `team` and which has a `SelectableComponent`. Stale or unknown IDs are dropped.
- **Despawn:** when a selected entity leaves the tree, its ID is removed at once, with the events
  below.
- **Events (E-02):** on each actual change, and only then, the manager emits:
  - `ENTITY_DESELECTED` for each removed ID;
  - `ENTITY_SELECTED` for each added ID;
  - one `SELECTION_CHANGED` with `payload.selected` holding the full ordered list.

  They go to `selection_events` (an `EventChannel`, optional). `CommandManager` builds its orders from these events. `selection_changed(ids)` is the same
  news as a signal. A listener on the channel needs no reference to the manager:

```gdscript
@export var selection_events: EventChannel

func _ready() -> void:
    selection_events.subscribe(func(event: GameEvent) -> void:
        if event.name == GameEvents.SELECTION_CHANGED:
            print(event.payload["selected"]))
```

Selection is dimension-agnostic. An entity is any registered node with a `team` and a
`SelectableComponent` under `Components`, so the 2D sandbox unit works the same way as a 3D
`BaseEntity`. The picking seam does the projection: the canvas transform in 2D, the camera ray in 3D.

Tests: `tests/gdscript/test_selection_by_id.gd` (3D), `tests/gdscript/test_selection_2d.gd` (2D), and
`tests/gdscript/test_selection_input.gd` (real mouse events over a HUD button, 2D and 3D).
