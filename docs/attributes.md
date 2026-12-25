# Attributes and modifiers (M10-01)

A small data-oriented evaluator for numeric gameplay values. The game defines what an attribute *is*
(Armor, Damage, BuildSpeed, MovementSpeed); the framework supplies stable identity, modifier
composition, revisions, and deterministic evaluation. It is not an RPG stat sheet: no catalog, no
balance values, no upgrade or tech rules.

## Pieces

| Piece | Where | Role |
|---|---|---|
| `AttributeDefinition`, `AttributeRegistry` | `addons/cohors/dotnet/Attributes/` | Stable ID, script key, unit label, default, `Min..Max`. The registry validates the whole list at build time and is immutable. |
| `AttributeSet` | `.../AttributeSet.cs` | Base values, modifiers, evaluation, revisions, removal, batches. Plain C#, tick-owned, not thread-safe. |
| `AttributeBridge` | `.../AttributeBridge.cs` | GDScript handle: definitions as Dictionaries, packed-array batches. |
| `AttackAttributes` | `addons/cohors/dotnet/Combat/AttackAttributes.cs` | The first consumer: `AttackSystem` reads damage, range and cooldown from attributes. |
| `MovementAttributes` | `addons/cohors/dotnet/Movement/MovementAttributes.cs` | Movement: the `MovementSystem` reads max speed (and optionally acceleration) from attributes (#342). |

## Contract

- **Value type**: 32-bit `float`. Counts, charges and tick durations stay integers in their owning systems.
  Determinism follows [determinism.md](determinism.md): same build, platform and configuration only;
  there is no fixed-point mode and no cross-platform lockstep promise.
- **Units** are a label on the definition (`"hp"`, `"px/s"`); the core never converts.
- **Ingress**: NaN and infinity are rejected for bases and modifier values; a rejected call changes nothing
  (batches are all-or-nothing and report the failing index). Definitions with a non-finite or inverted
  range, a default outside it, an empty or duplicate key, or a duplicate/out-of-range ID fail the registry build.
- **Scope**: entity only. Team, squad and player values are *owners*: a game keeps them as an entity (or
  an owner key as `ModifierSource`) and an adapter copies or applies them. There is no inheritance across scopes.

## Evaluation order

Per entity and attribute, always recomputed from the base and the live modifiers:

1. base: the explicit base, else the definition default;
2. **Add**: the sum of every add value, accumulated in modifier-ID order;
3. **Multiply**: the product of every factor (`1.5` = +50 %), in modifier-ID order;
   so the value is `(base + Σadd) × Πmul`;
4. **Override**: if any is live, its value replaces the result. Highest `Priority` wins; ties go to the
   lowest `ModifierSource` (owner keys before entities, then by value), then the lowest modifier ID;
5. **Clamp** to `Min..Max`. `±infinity` (float overflow) clamps to the bound; a `NaN` (∞ − ∞ or ∞ × 0) becomes
   the definition default.

Modifier IDs are issued in increasing order and never reused, and each entity's list stays in ID order, so
summation order is fixed. Because nothing is a running total, removing a modifier restores the earlier
value bit for bit.

## Lifetime and removal

A modifier has a stable `ModifierId`, a `ModifierSource` (an entity or a game-defined owner key), a target
entity, a priority and an optional `ExpiresAtTick`. Nothing expires on its own:

- `RemoveModifier` / `RemoveModifiers`: idempotent; unknown IDs are ignored.
- `RemoveBySource`: everything one upgrade, aura or owner applied.
- `ExpireDue(tick)`: the simulation calls it once per tick; removes `ExpiresAtTick <= tick`.
- `RemoveEntity`: the target was destroyed; its state and modifiers go.
- `PruneStale(isAlive)`: the orphan sweep for a host that does not call `RemoveEntity`: drops dead targets and
  modifiers whose *entity* source is dead. Owner-key sources are never pruned. Entities are keyed by
  full `EntityId`, so a recycled slot with a new generation never inherits old modifiers.

## Reads, revisions and cache

- Reads (`Evaluate`, `EvaluateBatch`, `TryGetBase`) are pure.
- Every mutating call that changed something bumps `Revision` once, so a batch is one revision. A batch
  read returns the revision it was evaluated at; the tick owns the set, so nothing changes mid-batch.
- Mutations mark entities dirty; `Recompute()` is the only writer of the cache. A read of a dirty entity is
  evaluated fresh rather than served stale. `DirtyCount` makes both states testable.

## GDScript

`AttributeBridge.configure(definitions)` takes an array of
`{id, key, unit, default, min, max}`; it returns `""` or the error name. Writes and reads are batches over
`PackedInt64Array` entity IDs (`set_base_batch`, `add_modifier_batch`, `remove_modifier_batch`, `evaluate_batch`).
`get_attribute_id(key)` resolves a key once at setup; do not look keys up per entity per frame.

## Combat consumer

`new AttackSystem(damage, targets, attributes, new AttackAttributes(damage, range, cooldown))`. The
attacker's profile is the single authored source: `AttackAttributes.Seed` writes it into the set as base
values, then modifiers layer on top. Damage rounds half away from zero and floors at 0; range and cooldown
floor at 0. An attacker the set does not know keeps its static profile. Tick attribute-bound attackers with
`AttackSystem.Tick(attacker, model, delta)`: a cooldown attribute that changes during a cooldown rescales the
remaining time by new / old, so the progress stays the same (#385); damage and range changes leave it alone.

## Movement consumer (#342)

`MovementSystem.bind_attributes(bridge, "movement_speed", "movement_acceleration")` (the keys are the game's;
the acceleration key is optional) makes slows, roots and buffs move units at another speed without the game
touching movement. One `MovementBackend.resolve_limits` batch per profile group reads every unit's limits
through `MovementAttributes.Resolve`; the system keeps them and reads them again only when something can have
changed them (the set's `Revision`, a unit registering or unregistering, the group's units, a profile edit,
`bind_attributes`; #357):

- The unit's `MovementProfile` is the **base**: `max_speed` and `max_acceleration` go through the unit's
  modifiers with `AttributeSet.EvaluateOver` (add, multiply, override, clamp). There is nothing to seed, and a
  base value set on the entity for these attributes is not read. The definition's `Min..Max` must cover the
  profile speeds (pixels per second in 2D).
- Slow `Multiply 0.75`, buff `Multiply 1.25`, root `Multiply 0` or `Override 0`. A negative result floors at 0.
  A rooted unit stands still and keeps its order (it is never treated as stuck), and is not pushed by
  separation; removing the modifier restores the speed bit for bit.
- A unit the set does not know, or a system without a binding, moves with its profile, unchanged.

The key is the unit's `entity_id` (`UnitEntity`, `UnitEntity2D`), so units need an `EntityRegistry`. Status
effects reach the set through `AttributeSetEffectSink`. See [movement.md](movement.md) ("Speed modifiers").
Other modules (production, economy, abilities) are not migrated.

## Benchmark

`attribute_evaluation` ([benchmarks.md](benchmarks.md)): four attributes, about 2.2 modifiers per unit, per tick
a 10 % modifier churn, a `Recompute`, and one batch evaluation of all four attributes of every unit.
Run on the shared 6-vCPU build VM (headless, `--warmup 120 --frames 300 --warmup-ms 5000 --measure-ms 10000`),
p50 / p95 per phase in ms:

| Units | churn | recompute | evaluate (4 attrs) |
|---|---|---|---|
| 1,000 | 0.068 / 0.084 | 0.094 / 0.115 | 0.100 / 0.120 |
| 5,000 | 0.319 / 0.371 | 0.493 / 0.546 | 0.496 / 0.528 |
| 10,000 | 0.662 / 0.772 | 1.025 / 1.153 | 1.003 / 1.060 |

Cost is linear in units. At 10,000 units the three phases together are about 2.7 ms p50 of a 33 ms tick.
This is the managed reference; no native tier is proposed (ADR-026 needs evidence this does not show).
Allocation and memory were not measured in this change.
