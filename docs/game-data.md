# Game data: Catalog and CatalogEntry (#405)

One record of **what a game can make and do**, read by production, requirements, the editor's Data table
(#411), and later the tech-tree graph (#400), the HUD command card (#401) and match setup (#402). Before it, cost, time
and population were call arguments of `ProductionComponent.request`, and prerequisites were registered in code.

User docs: [Game data](../website/content/docs/systems/game-data.mdx). Tests: `godot/tests/gdscript/test_catalog.gd`.

## Pieces

| Piece | Where | Role |
|---|---|---|
| `CatalogEntry` | `addons/cohors/features/catalog/catalog_entry.gd` | One unit, building, upgrade, ability or order: display, `scene` / `definition`, `cost` / `time` / `population`, `requires`, `hotkey`, `card_cell` (its command card cell, #415), `producer_kinds`. Data only. |
| `Catalog` | `addons/cohors/features/catalog/catalog.gd` | Ordered `entries`, custom `requirements`; lookups by id and producer kind; `get_warnings()`; `register_requirements()`. |
| `ProductionComponent` | `addons/cohors/features/construction/production_component.gd` | `producer_kind`, `use_economy(economy, stock)`, `request_entry(entry)`, `can_afford(entry)`, `get_entry(index)`. |
| `CohorsValidation` | `addons/cohors/editor/cohors_validation.gd` | Reports `Catalog.get_warnings()` as errors, in the inspector and `validate_project.gd`; `validate_catalog_entry(catalog, index)` gives one entry's share (`Catalog.get_entry_warnings`) for the Data table's rows. |
| `DataTableModel` | `addons/cohors/editor/data_table_model.gd` | The editor's Data table (#411): every entry of the project as a row, edited in place through the editor's undo; see [modules.md](modules.md). |

## Decisions

- **GDScript Resources**, like `MovementProfile` and `FormationLayout`: authored in the inspector, saved as
  `.tres`, no C# needed. `cost` is a typed `Dictionary[String, int]` keyed by the `EconomyModule` resource type.
- **`requires` resolution.** An id that is an entry becomes an `unlocked` predicate (the context's `unlocked`
  list says what the player has built or researched). Any other id must be a key of `Catalog.requirements`,
  whose definition Dictionary is inlined: `RequirementModule` has no predicate that refers to another stored
  requirement, so inlining keeps one evaluation per check. An id that is neither is a validation error, so a
  typo is never a silent "always locked". Every entry is defined, even with no `requires` (an empty `all`,
  which passes), so a consumer can check any entry id.
- **Command card (#415).** Every entry of a producer kind shows on that producer's command card at once, so
  `get_warnings()` reports two entries of one producer kind with the same `hotkey` or the same `card_cell`.
  `card_cell` (-1, -1) lets the card place the entry. See [hud.md](hud.md).
- **Cycles** are found by a depth-first walk over entry ids only (custom requirements cannot refer back), one
  message per back edge: `requires cycle: a -> b -> a`.
- **Producer kinds are an allow-list.** An entry is made only by the kinds it lists; a `ProductionComponent`
  with an empty `producer_kind` accepts any entry (tests, single-producer games).
- **Charging is opt-in and all-or-nothing.** `request_entry` charges only after `use_economy`, checks every
  amount before withdrawing any, and gives the charge back if the queue rejects the item. On cancel the stock
  gets `floor(amount * fraction)` per type, and the component is the **only refunder**: `cancel()` returns,
  and `production_cancelled` reports, a refund of 0 for a charged item, so a listener written for `request()`
  items that pays out `refund` cannot refund twice. Each item remembers the stock it was charged from.
  `use_population()` and the queue's reconfiguration in `_ready` drop queued items and return their charges in
  full (the player never got them). Freeing the component refunds nothing: a destroyed building loses what it
  had paid for. A refund a capacity-bound stock cannot take is lost with a warning (the economy's rule for
  every deposit; no remainder is kept for later). `request()` items are never charged, as before.
- **Order of a request.** `request_entry` validates the entry's numbers and configures the queue before it
  charges or records anything, so a first request on a component outside the tree keeps its charge. `request()`
  reserves its handle before enqueueing, so a `production_queued` listener that queues again gets its own
  handle and charge.
- **Requirements are the caller's.** `request_entry` does not check `requires`: the component has no
  requirement context. Callers check `RequirementModule.check(entry.id, context)` first.
- **`request_entry` needs a scene.** The queue maps items to `PackedScene`s and its signals carry them, so
  upgrade research without a scene is not queued here yet.
- **Base-builder demo.** It has one catalog per dimension (`base_builder_catalog_2d.tres`, `_3d.tres`) because
  the unit scene is a `Node2D` or a `Node3D`; `test_catalog.gd` checks both hold the same numbers.
