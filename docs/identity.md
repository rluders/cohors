# Entity identity (C-01)

Every entity has an `EntityId` (ADR-016), whether Node-based or data-oriented: an **index** plus a
**generation**, packed into 64 bits. This page is the single definition of the layout. The GDScript
helpers, the C# struct, and the future native core all follow it.

| Field | Bits | Notes |
|---|---|---|
| index | 0–31 | unsigned; `0xFFFFFFFF` is the invalid sentinel, so the largest index is `0xFFFFFFFE` |
| generation | 32–63 | unsigned; `0` is invalid, the first live generation is `1` |

`packed = (generation << 32) | index`. The invalid ID, `EntityId.INVALID` / `EntityId.Invalid`, has
index `0xFFFFFFFF` and generation `0`; its packed value is `0x00000000FFFFFFFF`.

## GDScript

`addons/cohors/core/entity_id.gd` (`EntityId`): an ID is a plain `int`, with static helpers
`pack`, `index_of`, `generation_of`, `is_valid`, `next_generation`, `format` (`"index:generation"` or
`"invalid"`), and `to_hex`.

**Signed caveat.** GDScript ints are signed 64-bit, so any ID with a generation of `0x80000000` or more
is negative. Read the halves only through `index_of`/`generation_of`, which mask them. Never order IDs
with `<` or `>`. Equality and hashing are those of `int`, so IDs are safe `Dictionary` keys and set
members. Do not use `Node.get_instance_id()` or `ObjectID` as identity; they are not stable across
frames or worlds.

## C#

`addons/cohors/dotnet/Core/EntityId.cs` (`RTSFramework.Core.EntityId`): a `readonly struct` with
`Index`, `Generation`, `Packed` (`ulong`), `IsValid`, `NextGeneration`, `ToString`, `ToHex`, and value
equality and hashing. `ToGodot()` and `FromGodot(long)` convert to and from the GDScript `int`; the
bits are the same. `default(EntityId)` (index 0, generation 0) is invalid.

## Generation wrap

`next_generation(0xFFFFFFFF)` returns `1`, skipping `0`. A wrapped ID must not alias a live entity:
the registry (C-02, M1-02) never reissues an index while a holder of the same generation could still
be live.

## Tests

`tests/data/entity_id_vectors.json` holds the shared vectors. Numbers in it are strings, because JSON
numbers lose precision above 2^53. `tests/gdscript/test_entity_id.gd` and
`tests/csharp/EntityIdTest.cs` both run them, so the two languages agree on every vector, on the
sentinel, and on the wrap.

## Registry (C-02)

`addons/cohors/core/entity_registry.gd` (`EntityRegistry`) is the one identity service of a world:
add one `EntityRegistry` node to each world scene. It is not an autoload and not a gameplay manager.

| Method | Result |
|---|---|
| `register(entity)` | a new `EntityId`; an entity already registered keeps its ID |
| `unregister(id)` | `false` for an invalid, stale, or unknown ID |
| `resolve(id)` | the entity, or `null` when the ID is stale or the entity was freed |
| `contains(id)`, `id_of(entity)` | membership, and the reverse lookup |
| `live_ids()`, `live_count()` | live IDs in ascending index order (deterministic), and their count |
| `EntityRegistry.find_for(node)` | the registry of `node`'s world (group `cohors_entity_registry`), or `null` with one warning |

A freed index is reused with the next generation, so a stale ID never resolves to the new occupant.
A slot that reaches generation `0xFFFFFFFF` is retired instead of wrapping. A scene with more than
one registry shows a configuration warning. Both sandboxes have one.

Set `events` to an `EventChannel` to receive E-01: `ENTITY_SPAWNED` on each new registration and
`ENTITY_DESPAWNED` on each unregistration, with the ID as `subject`.

## Entities

`BaseEntity` registers itself when it is ready and unregisters when it leaves the tree; no scene
assigns IDs by hand. Read `entity_id` (read-only) or `has_entity_id()`. After removal, or in a world
without a registry, the ID is `EntityId.INVALID`. Registration runs from `_notification`, which every
script in the inheritance chain receives, so a subclass whose `_ready` skips `super()` still
registers. Re-entering the tree after a reparent registers again with a new ID. The 2D sandbox unit
(`demo/sandbox/sandbox_unit_2d.gd`) does the same. Tests: `tests/gdscript/test_entity_identity.gd`.
Tests: `tests/gdscript/test_entity_registry.gd`.
