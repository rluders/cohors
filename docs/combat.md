# Damage model (C-16)

Health, damage, overkill, death, and repair are defined once, in `DamageModel`
(`addons/cohors/dotnet/Combat/DamageModel.cs`). It is pure managed code with no Godot types, so a
native port can mirror it.

## Rules

- `Apply(amount)` removes `min(amount, current)` health and returns a `DamageResult`: `Applied`,
  `Overkill` (the excess), `Remaining`, and `Destroyed`.
- `Destroyed` is true for the one call that takes health to zero. A dead model ignores damage, so
  death and its events happen once.
- Zero and negative amounts change nothing.
- `Repair(amount)` restores up to `MaxHealth`, returns the health restored, and does nothing for a
  dead model or when `IsRepairable` is false.
- Extension point: armor, resistances, and damage types would transform the amount before `Apply`
  subtracts it. They are not implemented (M6-01).

## How damage reaches each entity kind

| Entity | Entry point | Events |
|---|---|---|
| Simulation entity | `DamageSystem.Apply(target, amount, source)` looks up the model by `EntityId` | `DamageApplied` and `EntityDestroyed` records, in call order, drained by the host with `ClearEvents()` and forwarded to the combat channel |
| Node entity | `DamageableComponent.apply_damage(amount, source)` calls `DamageModelBridge`, which wraps the same `DamageModel` | `GameEvents.DAMAGE_APPLIED` and `ENTITY_DESTROYED` on the component's optional `event_channel` (E-04, see [events.md](events.md)) |

`DamageableComponent` keeps the `on_damage(amount)` and `on_destroyed()` signals for one milestone.
It holds no health arithmetic. Tests: `tests/csharp/DamageModelTest.cs`,
`tests/gdscript/test_damageable_component.gd`.

# Attack, targeting, and range (C-16, M6-02)

`AttackRules`, `AttackModel`, and `AttackSystem` (`addons/cohors/dotnet/Combat/`) decide whether an
attacker may hit a target and then apply damage through the damage model above. No Godot types, no clocks.

## Rules

- Check order: target dead, target friendly (same team, including the attacker itself), out of range,
  height, cooldown. A cooldown never hides an invalid target.
- **Range** is a ground-plane distance in world units (2D: x,y; 3D: x,z), compared as
  `dx² + dy² <= Range²`: a target exactly at `Range` is in range. Entity radii are not added.
- **3D height rule:** height does not change range. `AttackProfile.MaxHeightDifference` is infinite by
  default (ignored); when finite, `|Δheight|` above it fails with `height_out_of_range`.
- **Cooldown:** `AttackModel.Start()` after a landed attack, `Tick(delta)` with caller-supplied seconds.
  Refused attacks never start it.
- Failure reasons (the E-03 `ORDER_FAILED` `payload.reason`): `no_target`, `target_missing`,
  `target_dead`, `target_friendly`, `out_of_range`, `height_out_of_range`, `on_cooldown`,
  `line_of_fire_blocked`, `line_of_fire_unavailable` (direct-fire weapons only, see below).
  `on_cooldown` is reported to the attacker but not published as an order failure.
- `AttackTarget` is a shared handle: it holds an `EntityId` (or a fixed point), never a copied position
  or health. Every attacker or projectile holding the same instance resolves it through an
  `ITargetSource` on each check, so they all see the target move or die; `Retarget` switches all holders.
  A point target is range-checked only and cannot be damaged (projectile resolution is M6-03).
- Target acquisition is not part of this module.

## Direct-fire line of fire (M8-08)

`LineOfFire` (`addons/cohors/dotnet/Combat/LineOfFire.cs`) is the authoritative answer to "is the
straight path from here to there free of occluders?". A unit that is visible may still be unshootable:
Fog of War, team and explored state are never inputs.

- **Opt-in:** only a weapon with `AttackProfile.RequiresLineOfFire` is checked. Melee and other
  weapons are unchanged. `AttackSystem.TryAttack` runs the check after dead/friendly/range/height/cooldown
  pass and before damage and cooldown start, so a refused shot costs nothing. A blocked shot fails
  with `line_of_fire_blocked`; a shot that cannot be checked (no `AttackSystem.Geometry` snapshot, invalid
  or out-of-bounds coordinates, an occluder of unknown height, e.g. a navigation-blocked cell) fails closed with `line_of_fire_unavailable`.
  `AttackSystem.LastLineOfFire` keeps the blocking cell of the last check.
- **Query:** `LineOfFireQuery` (start/end ground position, start/end height, optional source/target IDs;
  the IDs are carried, not tested) plus `LineOfFirePolicy`. Result outcomes: `Clear`, `Blocked`,
  `InvalidInput`, `OutOfBounds`, `UnsupportedGeometry`, with the first blocking cell and the snapshot `Generation`. The snapshot carries no blocker identity,
  so none is reported; a caller that needs it maps the cell to its own entity.
- **Coordinates:** ground position is `(x, y)` in 2D and `(x, z)` in 3D; 3D height is absolute `y`.
  2D has no height axis, so `LineOfFireQuery.From2D` puts both endpoints on one constant plane height that is
  compared with occluder tops. Cells map as `floor((p - origin) / cellSize)`.
- **Collision policy:** an occluder covers the cell from the ground up to its top height; the segment is
  blocked in a cell when its lowest height over that cell is strictly below the top, so grazing exactly at the
  top is clear. A segment through an exact cell corner tests both side cells. The cells holding the start and end
  points are skipped by default (`IgnoreEndpointCells`), so a target that is itself a building is not
  blocked by its own cell. Heights are the positions the caller passes; add any muzzle or chest offset there.
- **Geometry source:** the query reads the shared `EnvironmentGeometrySnapshot` ([environment-geometry.md](environment-geometry.md),
  M8-10) and stores no occluders itself. An `Occluder` cell with a top height is tested; an `Occluder` cell without
  one (including navigation-blocked cells) gives `UnsupportedGeometry`; `Open` and `Unknown` cells never obstruct
  (Unknown is not an implicit wall, so a game that wants a closed world authors its walls).
- **Snapshots and revisions:** `EnvironmentGeometryPublisher.Commit()` publishes an immutable snapshot with a new
  `Generation` (nothing changed keeps the same snapshot). The host commits once per tick and hands the snapshot to
  `AttackSystem.Geometry`, so destroying or adding a blocker takes effect at the next commit, not mid-tick. A cached
  result is valid only while the snapshot generation equals `LineOfFireResult.Generation`; the kernel keeps no cache.
- **Batches:** `LineOfFire.QueryBatch(snapshot, queries, results, policy)` answers every query against one
  snapshot in input order with no allocation and no engine call; `LineOfFireBridge.QueryBatch` is the one-call
  GDScript form (`Vector3(x, height, z)` points, packed outcome ints).
- **Validation, launch, impact:** this query is the pre-attack and launch-time check; `AttackSystem` runs it, but the projectile launch path
  (`ProjectileAttackComponent.launch`, `AttackBridge.Check`) does not, so the host must call it and reject
  non-clear results before launching a direct-fire projectile. It is not an impact
  guarantee: `ProjectileSimulation` still resolves hits and damage by itself (unchanged, ground-plane distance),
  and a clear launch-time answer is not reused as a hit rule. Blockers or targets that move while a projectile
  flies need a future swept-collision step that re-queries per step. Ballistic arcs, penetration, cover and
  hit chance are out of scope.

Cost: [performance/line-of-fire/report.md](performance/line-of-fire/report.md) (about 2-3 us per pair in a Debug build, no allocation per query).

Demo: `demo/combat/line_of_fire_2d.tscn`, `line_of_fire_3d.tscn`. Tests: `tests/csharp/LineOfFireTest.cs`,
`tests/gdscript/test_line_of_fire.gd`.

## Entry points

| Entity | Entry point | Events |
|---|---|---|
| Simulation entity | `AttackSystem.TryAttack(attackerId, state, model, target)` | `AttackStarted`, `AttackCompleted`, `AttackFailed` buffers, plus the damage model's `DamageApplied`/`EntityDestroyed` (E-04) |
| Node entity | `AttackComponent.try_attack(target)` (`MeleeAttackComponent.attack`) via `AttackBridge` | `ORDER_FAILED` on the component's `event_channel`; damage through the target's `DamageableComponent` |
| Node entity, ranged | `ProjectileAttackComponent.launch(simulation, target_id, target)` spawns through `ProjectileSimulationBridge`; an optional `AttackTarget` (which must hold a unit; point handles are refused) is validated by the same `AttackBridge` rules | `projectile_launched(id)`; hits, timeouts and the damage sink are in [projectiles.md](projectiles.md). The host must provide targets (`SetTargets`) and call `SetDamageSink`; without a sink a hit applies zero damage |

`attack_failed(reason)` and `applied_damage(damage)` / `projectile_launched(id)` signals remain for
one milestone. Tests: `tests/csharp/AttackSystemTest.cs`, `tests/gdscript/test_attack_component.gd`.

# Squads and abilities (C-19, M6-06, M9-01)

`SquadRegistry` and `Ability` (`addons/cohors/dotnet/Gameplay/`) are a grouping layer and a
data-plus-hook model. Neither runs a simulation of its own; no Godot types except the
`AbilityDefinition` Resource.

## Squads

Squads are logical membership over `EntityId`s: join, leave, transfer, despawn cleanup, leader
election, atomic batches and per-member order results. The contract is in [squads.md](squads.md);
tests are in `tests/csharp/SquadRegistryTest.cs`.

## Abilities

- `AbilityDefinition` (Resource) holds id, cooldown, range, target rule (`Hostile`, `Friendly`, `Any`),
  an `EffectId`, and an `Amount`.
- `Ability.TryUse` checks cooldown, target existence, liveness, team rule, then range (inclusive).
  A refusal returns an `AbilityFailure` (reason string for E-03 `OrderFailed`) and never starts the
  cooldown; a success starts it and runs the effect once.
- **Extension point:** implement `IAbilityEffect.Apply(in AbilityContext)` using public contracts
  (`DamageSystem`, economy, commands) and register it under an effect id in `AbilityLibrary`.
  `DamageBoltEffect` is the one shipped example. Buffs, auras and scripting are out of scope.

## Ability runtime (M10-02)

`AbilityRuntime` (`Gameplay/AbilityRuntime.cs`) extends the C-19 model into a tick-owned runtime; `Ability.TryUse`
stays as the caller-driven baseline and `AbilitySpec.FromDefinition` converts an `AbilityDefinition` once.

- **Definition vs state:** `AbilitySpec` is immutable (stable id, target kind, rule, range, tick timings, opaque
  `Cost` and `Payload`). Each owner holds slots with their own cooldown, charges and cast. A second slot of the
  same ability needs `Grant(..., allowDuplicate: true)`.
- **Staging:** `Submit` only queues. `Tick(tick)` advances timers (cooldown, charge recharge), completes casts
  due, then resolves staged requests ordered by submission sequence, then owner id. Duplicate requests are not
  deduplicated; the later one meets the state the earlier left. Call `Tick` once per simulation tick.
- **Units:** cooldowns, cast delays and charges are integer ticks. Seconds convert once, rounded up
  (`AbilitySpec.SecondsToTicks`). A use at tick T with cooldown N is allowed again at tick T+N.
- **Validation order** (first failure wins, nothing consumed): slot, passive, owner, availability hook, busy,
  cooldown, charges, target kind, target exists/alive/team rule, range (inclusive; `Range <= 0` is unlimited), cost.
  Target kinds: `None`, `Self`, `Entity`, `GroundPoint` (areas: a point plus a payload radius).
- **Atomicity:** the cost is reserved (`IAbilityCostPolicy`), the handler runs, then the cost is committed and
  cooldown/charge used. A handler rejection or exception releases the cost and starts no cooldown. If the effect ran but the
  cost commit throws, the effect is paid for: cooldown/charge are spent and the result is `HandlerFailed`
  (`cost_commit_failed`).
- **Casts** (`CastTicks > 0`) hold the reservation until completion, then re-check owner and target.
  `Cancel`/`Interrupt` end the cast (`Cancelled`/`Interrupted`), a vanished target ends it as `TargetInvalidated`,
  `RemoveOwner` as `OwnerDestroyed`; each releases the cost, starts no cooldown and never retries.
- **Events:** every request ends in exactly one `AbilityResult` (outcome, reason, handler payload), emitted after
  the cost was committed or released (`Results` / `ClearResults`).
- **Passives:** `IAbilityHandler.Grant/Revoke` apply and remove effects through public contracts (attributes
  and modifiers when M10-01 lands); there is no separate stat pipeline.
- **Availability:** `AbilityRuntime.Availability` lets game policy (for example M8-05 research) gate abilities.
- **GDScript:** `AbilityRuntimeBridge` takes definitions as Dictionaries and handlers as Callables, a packed
  target table per tick (`SetTargetStates`) and returns results as one array (`DrainResults`). The handler runs
  only on accepted activations. Tests: `tests/gdscript/test_ability_runtime_bridge.gd`.
- **Examples** (in `tests/csharp/AbilityRuntimeTest.cs`): an entity ability (bolt via `AbilityEffectHandler`) and a
  player-level ability (ground-point scan owned by a player id, spending through the cost seam, no position needed).

Tests: `tests/csharp/SquadAbilityTest.cs`, `tests/csharp/AbilityRuntimeTest.cs`.


# Cover and terrain queries (M8-09)

Cohors reports **facts**; the consuming game decides what they mean. Nothing here returns a damage,
accuracy or penetration number, and cover is never a field on the target: it depends on the
attacker-target pair, the geometry and the heights.

## Contract (`addons/cohors/dotnet/Combat/Cover*.cs`)

- `CoverQuery.Evaluate(geometry, CoverRequest)` / `EvaluateBatch`: attacker ground position and height,
  target ground position, height and footprint radius. Returns `CoverResult`: `Exposure` in [0,1],
  `CoverClass` (`None`, `Light`, `Heavy`, `Full`), sample and blocked counts, the first blocking cell
  and the geometry `Revision` read.
- `CoverQuery.GetTerrainFacts(geometry, ground)` / `GetTerrainFactsBatch`: elevation, slope (degrees,
  from the four edge neighbours), `Occludes` (the cell is a known occluder) and the opaque `ushort` terrain tag (0 = none).
- `ICombatFactsPolicy<TModifier>`: the game-owned extension point mapping `CoverResult` plus attacker
  and target `TerrainFacts` to the game's own modifier. Cohors ships no implementation.
- `ICoverGeometry` is the read-only data source, in the shared `EnvironmentCell` form.
  `SnapshotCoverGeometry` implements it over one committed `EnvironmentGeometrySnapshot` (M8-10,
  `docs/environment-geometry.md`); `Revision` is the snapshot `Generation`. Cover keeps no occluder or tag
  store of its own, and navigation cost is never read.

## Semantics

- **Sampling:** the centre of the target footprint plus 8 points on a ring at the footprint radius (radius 0:
  centre only). One ray per sample from the attacker. `Exposure` = unblocked samples / samples.
- **Classes** (classification only): `None` all samples reach; `Light` some blocked, exposure >= 0.5;
  `Heavy` exposure < 0.5 but > 0; `Full` none reach.
- **Heights:** the ray height is linear from the attacker height to the target height. A cell blocks when
  it is an occluder and its top is strictly above the ray where it crosses the cell, or its top height is
  unknown (a known occluder of unknown height, such as a navigation-blocked cell, blocks at every height). The attacker's
  cell and the target centre's cell are skipped.
- **Multiple blockers / large targets / partial cover** follow from the samples: more blocked samples
  lower exposure; a narrow blocker partly covers a large target.
- **Missing data:** a cell with `Unknown` or `Open` occlusion never blocks (no inferred cover). Top height 0
  is a real flat occluder, distinct from an unknown height. Tag 0 means none; a tag is never inferred from
  navigation cost.
- **Directional:** swapping attacker and target, or moving the attacker around the target, can change the result.
- **2D / 3D:** 2D passes (x, y) and heights 0; 3D passes (x, z) as the ground vector with y as height.
  Floor and boundary semantics are those of C-08. Out-of-bounds or non-finite input returns a status
  (`OutOfBounds`, `InvalidInput`), batches keep input order.
- **Dynamic world:** a query reads one pinned snapshot, so a batch sees one generation. A moving blocker is
  staged on the `EnvironmentGeometryPublisher` (clear the old cell, set the new one) and published by
  `Commit()` at the tick boundary; queries on an older adapter keep the older generation. A commit with no
  change keeps the generation. Build a new `SnapshotCoverGeometry` from `Current` after each commit.
- **Navigation separation:** movement cost stays in `NavigationWorld`/`NavigationProfile`; the combat
  queries do not read it.

GDScript uses the same contract through `CoverBridge` (`Configure`, `SetElevation`, `SetOccluder`,
`ClearOccluder`, `SetTerrainTag`, `Commit`, `Query`, `GetTerrainFacts`), which owns a publisher; edits are
staged until `Commit()`. It returns Dictionaries of the same fields (terrain tag as an int).
Tests: `tests/csharp/CoverQueryTest.cs` (including two game policies over the same facts),
`tests/gdscript/test_cover_bridge.gd`.
