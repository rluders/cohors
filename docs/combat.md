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
- Optional absorption layers (shields, barriers) take a hit before health and regenerate with the tick; see
  [Absorption layers](#absorption-layers-shields-and-barriers-378).
- Optional downed rules put an entity down at zero health instead of destroying it; see
  [Downed state and rescue](#downed-state-and-rescue-455).
- `Repair(amount)` restores up to `MaxHealth`, returns the health restored, and does nothing for a
  dead model or when `IsRepairable` is false.
- Damage types and armor classes do not live in the model: one resolver turns the raw amount into the
  amount `Apply` subtracts (next section).
- `SetMaxHealth(max, policy)` (#445) changes the maximum in place, for an upgrade, a veterancy level, an aura
  or a temporary boost. Layers keep their values and armor; repairability, the resolver and the attribute
  binding stay. `MaxHealthPolicy` says what current health becomes, clamped to the new maximum: `KeepAmount`,
  `KeepRatio` (rounded half away from zero) or `AddDifference`. It never kills and never revives: a live model
  keeps at least 1 health (so a maximum of at least 1), a dead or downed (#455) one keeps 0. It returns whether anything changed.

## How damage reaches each entity kind

| Entity | Entry point | Events |
|---|---|---|
| Simulation entity | `DamageSystem.Apply(in DamageRequest)` resolves the request (see below) and looks up the model by `EntityId` | `DamageApplied` and `EntityDestroyed` records, in call order, drained by the host with `ClearEvents()` and forwarded to the combat channel |
| Node entity | `DamageableComponent.apply_damage(amount, source, damage_type, kind)` calls `DamageModelBridge`, which resolves the hit and wraps the same `DamageModel` | `GameEvents.DAMAGE_APPLIED` and `ENTITY_DESTROYED` on the component's optional `event_channel` (E-04, see [events.md](events.md)) |

Both kinds of event say how the hit arrived (#375), so a presenter can pick one impact per damage type
and source: the C# records carry `DamageType` (`DamageTypeId`) and `Kind` (`DamageSourceKind`) copied from
the `DamageRequest`; the GDScript payloads carry `damage_type` (the `StringName` passed to `apply_damage`,
`&""` when untyped) and `kind` (`DamageSource`). `ENTITY_DESTROYED`/`EntityDestroyed` carry those of the
killing hit. Every path fills them: attacks, projectiles, abilities and area damage. The other keys are
unchanged.

`DamageableComponent` keeps the `on_damage(amount)` and `on_destroyed()` signals for one milestone.
It holds no health arithmetic. `set_max_health(value, policy)` forwards to `DamageModelBridge.set_max_health`;
setting the `max_health` property after `_ready` does the same with `MaxHealthPolicy.KEEP_RATIO` (before `_ready`
it is the starting maximum, at full health). A change emits `max_health_changed(max_health, current_health)` and
publishes `GameEvents.MAX_HEALTH_CHANGED`, never `DAMAGE_APPLIED`, so a health bar can follow it. Each change
publishes its event, then emits its signal; a change made by a listener of either is announced after the one in
progress, so listeners see the transitions in order and the last values match the model. Tests: `tests/csharp/DamageModelTest.cs`,
`tests/gdscript/test_damageable_component.gd`.

## Damage types, armor classes and the damage resolver (#337)

Counters (kinetic against heavy armor, siege against buildings) are one seam, not a check on every path.
Types are in `addons/cohors/dotnet/Combat/DamageResolution.cs`.

- **Request:** every source builds one `DamageRequest(Attacker, Target, Amount, Type, Source)`: the raw
  integer amount, an opaque `DamageTypeId` (`Untyped` = 0 by default) and the `DamageSourceKind`
  (`Attack`, `Projectile`, `Ability`, `Area`). `DamageSystem.Apply(in DamageRequest)` is the only entry point.
- **Resolver:** `DamageSystem.Resolver` (`IDamageResolver.Resolve(in DamageRequest) -> int`) is called
  exactly once per request, for every source, before `DamageModel.Apply`; an unknown target never reaches
  it. Null (the default) applies the raw amount: without a resolver, behaviour is exactly as before.
- **Paths:** `AttackSystem` sends `AttackProfile.Damage`/`DamageType` as an `Attack` request.
  `ProjectileSimulation` hands `ProjectileSpec.Damage`/`DamageType` to its `IProjectileDamageSink` as a
  `Projectile` request; `DamageSystem` implements the sink, so wire the simulation to it and hits resolve
  like everything else. `DamageBoltEffect` sends an `Ability` request of `AbilityDefinition.DamageType` (the runtime's
  `AbilityEffectHandler` uses the same definition). GDScript gets the id as the last argument of
  `AbilityLibraryBridge.effect_requested`; `DamageTypeMatrixResource.get_damage_type_id(name)` and
  `get_damage_type_name(id)` convert between names and ids. `AreaDamage` sends one `Area` request per
  target in the area (next section).
- **Armor class:** stored in the damage registry, next to the health: `DamageSystem.Register(id, maxHealth,
  isRepairable, armor)`, `SetArmorClass`, `ArmorClassOf` (`IArmorClassSource`). `ArmorClassId.None` (0) is
  the default. It is not an attribute (M10-01): a game that wants armor modifiers calls `SetArmorClass`.
- **Matrix:** `DamageTypeMatrix(damageTypeCount, armorClassCount, rounding, minimumDamage)` is the shipped
  data-driven table; ids are 1-based, every cell starts at 1. `DamageTypeMatrixResolver(matrix, armorSource)`
  is the resolver over it (usually `new DamageTypeMatrixResolver(matrix, damageSystem)`). `Apply` computes
  `raw × multiplier` once, rounds once (`HalfUp` default, `Down`, `Up`) and floors a positive hit at
  `MinimumDamage` (default 1; 0 allows immunity). Untyped damage, `ArmorClassId.None`, ids outside the table
  and amounts <= 0 pass through unchanged; a product at or above `int.MaxValue` saturates there. These
  pass-through rules are the matrix's: a custom resolver sees every request and decides for itself. The product is computed in `decimal` with the multiplier read to
  7 significant digits, so an authored 0.7 is exactly 0.7 (5 × 0.7 = 3.5 → 4).
- **Rounding with attributes:** `AttackAttributes` rounds the evaluated damage attribute to a whole number
  (half away from zero, floored at 0) because `AttackProfile.Damage` is an integer: that integer is the raw
  amount of the request. The resolver then applies the matrix to it and rounds once more, and nothing after
  the resolver rounds. So a 10.5 attribute against a 0.5 cell is 11 × 0.5 = 5.5 → 6. No path rounds twice
  for armor: the attribute step produces the weapon's damage, the resolver its effect on the target.
- **Node entities and GDScript:** `DamageTypeMatrixResource` (Resource) authors the table by name:
  `DamageTypes`, `ArmorClasses`, row-major `Multipliers` (one row per damage type; missing cells are 1),
  `Rounding`, `MinimumDamage`. Give it to `DamageableComponent.damage_types` with the entity's `armor_class`;
  `apply_damage(amount, source, damage_type, kind)` then resolves through the same
  `DamageTypeMatrixResolver` (`DamageModelBridge.set_damage_types` and `apply_typed_damage`). The bridge
  reads the table and its names once, when bound: setting `damage_types` or `armor_class` rebinds it. An unknown armor class or damage type
  name warns and is unmodified. `AttackComponent.damage_type` and `ProjectileData.damage_type` carry the
  name; the projectile damage sink receives it as its fourth argument. C# code gets the matrix with
  `ToMatrix()` and the ids with `DamageTypeOf`/`ArmorClassOf`.

Out of scope: damage over time. Shields are absorption layers (next section). Tests: `tests/csharp/DamageResolverTest.cs`,
`tests/gdscript/test_damage_types.gd`. Demo: the combat demo's red target is heavily armored.

### The damage matrix grid in the inspector (#409)

Selecting a `DamageTypeMatrixResource` in the editor shows one grid in place of the three arrays
(the `damage_matrix` editor module; `Rounding` and `MinimumDamage` keep their usual editors):

```text
type \ class   light   heavy   building
kinetic         1.00    0.25    0.50      <- red cells: below 1 (weak)
siege           0.50    1.50    2.00      <- green cells: above 1 (strong); grey: 1
[New damage type] [Add damage type]   [New armor class] [Add armor class]
Preview: [100] [siege] [heavy]  100 damage of type siege against class heavy: 150
```

- Rows are damage types and columns armor classes. Each name is an editable field (Enter or leaving
  the field renames it) with move (↑ ↓ for a type, ← → for a class) and remove (✕) buttons. Adding,
  removing and moving reshape `Multipliers`, so every other cell keeps its value; new cells are 1.
  Empty and duplicate names are refused: an id is a name's position, so a second copy would be unreachable.
- Every edit is one `EditorUndoRedoManager` action that writes `DamageTypes`, `ArmorClasses` and
  `Multipliers` together. An edit also writes a full-size `Multipliers` (a short array gets its missing
  cells as 1, extra trailing values are dropped); just opening the resource changes nothing.
- The preview calls the resource's own `resolve`, so rounding and the minimum are the runtime's. That
  is why `DamageTypeMatrixResource` is a `[Tool]` script: in the editor a non-tool C# script has no methods.
- The reshaping lives in `addons/cohors/editor/damage_matrix_model.gd` (`DamageMatrixModel`, no UI).
  Like every plugin-loaded script it does not name the C# type (#370, #371): it detects the resource by
  its script path and uses `get`, `set` and `call`. Tests: `tests/gdscript/test_damage_matrix_model.gd`.

## Absorption layers: shields and barriers (#378)

An energy shield, plating, or a temporary barrier from an ability takes damage before health. A shield has
state (its value, a regeneration delay), so it cannot be an `IDamageResolver`, which is a pure function of the
request. It lives in `DamageModel`, next to health. Types are in `addons/cohors/dotnet/Combat/AbsorptionLayer.cs`.

**Decisions.**

1. **Order of resolution.** A layer may have its own armor class (`AbsorptionLayerSpec.Armor`). The raw amount
   is resolved against the first live layer's class; the layer absorbs what it can; the unabsorbed share of the
   *raw* amount (`raw × (resolved − absorbed) / resolved`, rounded half away from zero once) goes on to the next
   layer and finally to health, where it resolves against the entity's own armor as before. So an energy bolt
   can be strong against a plasma shield and the rest still meets the heavy hull at the hull's multiplier. A layer
   without a class (`ArmorClassId.None`) takes the raw amount (the matrix passes `None` through). A live layer that
   the hit resolves to 0 against (a 0 cell with `MinimumDamage` 0) stops the hit: it is immune and nothing passes.
2. **Overflow.** The hit that breaks a layer carries its rest on, to the next layer and then health. A layer with
   `StopsOverflow` ends the breaking hit there instead (a barrier that "pops" and protects one last time).
3. **Several layers.** An ordered list of at most `DamageModel.MaxLayers` (4), hit in ascending
   `AbsorptionLayerSpec.Order` (equal orders: the layer added first). Each layer has an opaque `Key` the game picks;
   adding a layer with a key that exists replaces it, full (casting a barrier again refreshes it). A broken layer
   is skipped until it regenerates.

**Rules.**

- **State:** `Maximum` (and the starting value), `Current`, `RegenerationPerSecond`, `RegenerationDelaySeconds`.
  Every accepted hit on the entity (amount > 0, alive), including one that only reached health, restarts the
  delay of every layer and drops any partial regeneration. After the delay a layer regains
  `RegenerationPerSecond` per second, in whole points (the fraction carries over between ticks), never above its
  maximum. A dead model never regenerates. Repair restores health only.
- **Tick:** time is the caller's delta, never a clock: `DamageSystem.Tick(delta)` (simulation entities, once per
  tick with the fixed step, entities in packed `EntityId` order) or `ShieldComponent.tick(delta)` (node entities).
  Only the part of a step after the delay regenerates. Same calls, same results: a replay repeats them.
- **Broken and restored:** a layer is broken by the hit that takes it to zero (reported once) and restored when
  it regenerates above zero again (reported once). `AbsorptionLayer.IsBroken` holds between the two.
- **Attributes (M10-01):** `AbsorptionLayerSpec.Attributes` (`ShieldAttributes(Maximum, Regeneration)`) names the
  attributes that change the maximum and the regeneration. The spec's values are the base and the entity's
  modifiers apply over them (`AttributeSet.EvaluateOver`, as for movement speed), so a +50 % shield upgrade is a
  multiply of 1.5. The maximum rounds half away from zero. A full layer stays full when its maximum changes,
  otherwise its value is clamped. The values are read when the layer is added and on the next tick after the set's
  revision changed.
- **Results:** `DamageResult.Absorbed` is the total the layers took; `Requested`, `Applied`, `Overkill` and
  `Remaining` keep describing health, so `Requested` is the resolved amount that reached it. `DamageModel.LastLayerHits`
  lists each layer the last hit reached (`LayerHit`: key, absorbed, remaining, broken).
- **Resolver calls:** without layers, `Resolve` runs once per request, exactly as before. With layers,
  `IDamageResolver.ResolveAgainst(request, layerArmor)` runs once per live layer the hit reaches (with the raw
  amount left) and `Resolve` once for what reaches health. `ResolveAgainst` has a default that ignores the layer's
  class and calls `Resolve`, so existing resolvers keep compiling; `DamageTypeMatrixResolver` reads the class.
- **Without a layer nothing changes:** the same results, the same single resolver call and no new events.

**Events.** `DAMAGE_APPLIED` keeps meaning "health removed". A hit records, in order, one `DamageAbsorbed`
(target, source, layer key, amount, the layer's value after it) per layer it reached, a `ShieldBroken` for the
layer it took to zero, then `DamageApplied` and `EntityDestroyed` as before. `Tick` records `ShieldRestored`. On
`DamageSystem` they are `AbsorbedEvents`, `BrokenEvents`, `RestoredEvents`, cleared by `ClearEvents()`. Node
entities publish `GameEvents.DAMAGE_ABSORBED`, `SHIELD_BROKEN` and `SHIELD_RESTORED` on the
`DamageableComponent`'s `event_channel` ([events.md](events.md)).
`DamageAbsorbed` and `ShieldBroken` also carry the hit's `DamageType` and `Kind` from the `DamageRequest`, and
`DAMAGE_ABSORBED` and `SHIELD_BROKEN` the `damage_type` and `kind` payload keys, like `DAMAGE_APPLIED` (#393):
a shield-ripple presenter can tell a bolt from a blade also when the layers take the whole hit and no
`DAMAGE_APPLIED` follows. `ShieldRestored` has no hit and carries neither. The other fields are unchanged.

**Entry points.**

| Entity | Add a layer | Advance | Read |
|---|---|---|---|
| Simulation entity | `DamageSystem.AddLayer(id, spec)`, `RemoveLayer(id, key)`; `DamageSystem.Attributes` for attribute-driven layers | `DamageSystem.Tick(delta)` | `TryGetModel(id, out model)`, `model.Layers` / `FindLayer(key)` |
| Node entity | a `ShieldComponent` next to the `DamageableComponent` (exports `max_shield`, `regeneration_per_second`, `regeneration_delay`, `armor_class` (a name in `damage_types`), `stops_overflow`, `order`); `bind_attributes(attributes, max_key, regeneration_key)` | `_physics_process` (`auto_step`) or `tick(delta)` from a fixed-step host | `get_current()`, `get_maximum()`, `get_fraction()`, `is_broken()` |

`ShieldComponent` holds no shield arithmetic: it adds its layer to the `DamageableComponent`, whose
`DamageModelBridge` owns the model (`add_layer`, `tick_layer`, `get_layer`, `bind_attributes`). A temporary barrier
is a layer the game adds and removes (`RemoveLayer`, or freeing the `ShieldComponent`); its duration belongs to the
ability or status effect that grants it.

**Presentation gets data only:** the fraction (`ShieldComponent.get_fraction()`, `AbsorptionLayer.Fraction`) and the
event of a hit (`ShieldComponent.hit(absorbed, source)`, `broken(source)`, `restored()`, or the channel events).
How a shield looks (impact ripples, collapse, regeneration glow) belongs to the game; the MIT
[Energy Shield](https://store.godotengine.org/asset/nojoule/energy-shield/) shader is the kind of effect these drive.
`CombatFx` plays impacts on `DAMAGE_APPLIED` only, so a hit the shield took entirely shows no hull spark.

Tests: `tests/csharp/AbsorptionLayerTest.cs` (absorb, overflow and its stop, several layers in order, the
regeneration delay, broken and restored once each, typed damage against the layer's class, area damage, attributes,
replay equality, unchanged results without a layer), `tests/gdscript/test_shield_component.gd`. Demo: the combat
demo's red target carries a plasma shield (2D and 3D).

## Downed state and rescue (#455)

A medic game, a hero that can be revived or a vehicle that can be recovered needs a state between alive and
destroyed. It is opt-in per entity: `DamageModel.SetDownedRules(DownedRules)` (simulation entities:
`DamageSystem.SetDownedRules`; node entities: a `DownedComponent` next to the `DamageableComponent`). The rules and
the state live in the model (`addons/cohors/dotnet/Combat/DownedState.cs`, `DamageModel.cs`); the node only holds the
authored values and checks the rescuers. Counts are simulation ticks, so a replay at the same tick rate repeats them.

- **Down.** The hit that takes health to zero reports `DamageResult.Downed` instead of `Destroyed`. The entity is
  still alive (`IsAlive`) and `IsDowned`; `DownedState.DownedBy` keeps the hit's source (the kill credit), damage type
  and kind. Layers neither absorb nor regenerate and `Repair` does nothing: only a rescue brings it back.
- **Bleed out.** `TickDowned()`, once per tick, counts `BleedOutTicks` down while nobody works on it; at zero it is
  destroyed (`DownedOutcome.BledOut`). `BleedOutTicks <= 0` has no timer.
- **Finished off.** Damage while down (resolved, so armor still applies) adds up in `DamageTaken`; the hit that takes
  it above `FinishDamage` destroys the entity (`0`: any hit; negative: never). It is reported as
  `DamageResult.DownedDamage`, not as `Applied`: there is no health to remove, so no `DAMAGE_APPLIED` follows.
- **Rescue.** `StartRescue(rescuer)` adds a rescuer; while at least one works, the timer stops and each tick adds one
  tick of work, whatever the number of rescuers. After `RescueTicks` the entity is back with
  `RescuedHealth(MaxHealth)` (`RescueHealthShare` of the maximum, half away from zero, at least 1) and
  `DownedOutcome.Rescued`. `StopRescue` removes one; when the last one leaves, the work waits
  (`RestartInterrupted` false) or starts again from zero (true), and the timer runs on. `Rescuer` is the first one
  still working, so a second rescuer keeps a rescue going when the first is killed.
- **Destroyed once.** The destruction is reported once, when it bleeds out or is finished off, and its killer is
  `DownedBy`, not the finisher: kill credit goes to whoever put it down. `EntityDestroyed` (and the node's
  `ENTITY_DESTROYED`) carry the downing hit's damage type and kind. A model without rules behaves as before; its
  `DamageResult`s are the same values.

`DamageSystem.Tick` advances every downed entity once, in packed `EntityId` order, after the layers, and records
`EntityRescued` and the bleed-out's `EntityDestroyed`; `Apply` records `EntityDowned`. `StartRescue` and `StopRescue`
are the host's: range and who may rescue are game rules on the simulation path.

**Node entities.** `DownedComponent` (`addons/cohors/features/combat/downed_component.gd`) exports `bleed_out_ticks`,
`finish_damage`, `rescue_ticks`, `rescue_health_share`, `restart_interrupted_rescue`, `rescue_range`,
`targetable_while_downed`, `counts_while_downed` and `auto_step`. `begin_rescue(rescuer)` returns `""` or the
`check_rescue` reason (`not_downed`, `no_rescuer`, `rescuer_is_target`, `rescuer_hostile`, `rescuer_dead`,
`rescuer_downed`, `contained`, `out_of_range`, `already_rescuing`); `end_rescue(rescuer)` is an order away. Each
`tick()` drops the rescuers that died, went down, left `rescue_range` (ground plane) or entered a container, with
`rescue_interrupted(rescuer, reason)`, then runs the model. Signals: `downed(source)`, `rescued(rescuer)`,
`lost(killer, cause)`, `rescue_started`, `rescue_interrupted`, `damaged_while_down(amount, source)`; reads:
`is_downed()`, `get_ticks_left()`, `get_rescuer()`, `get_rescuers()`, `get_rescue_ticks_left()`,
`get_rescue_progress()`, `get_downed_by()`, `get_downed_damage()`. The `DamageableComponent` publishes
`ENTITY_DOWNED` (other: the source) and `ENTITY_RESCUED` (other: the rescuer, `payload.health`), and
`ENTITY_DESTROYED` with `payload.downed`, `cause` (`bled_out`, `finished`, `component_removed`) and `finished_by`.

Removing the `DownedComponent` while its entity is down ends the episode through the same loss (#478): unless a
`DownedComponent` is back on the entity by the end of the frame (reparenting, exit and enter in the same frame, keeps
the episode), the `DamageableComponent` destroys it with `ENTITY_DESTROYED` once, `other` the one that put it down,
`cause` `component_removed` and `finished_by` INVALID, and `lost(killer, &"component_removed")` if the component still
exists. A loss rather than a rescue: nothing did the rescue work, and the host removes a destroyed entity from the
population and match counts as usual, so an exclusion made with `counts_while_downed` off ends with it. An entity
taken out of the tree as a whole keeps its episode; it resolves the same way if it comes back without the component.

While down a unit is out of action, through the existing seams:

| Seam | Rule |
|---|---|
| Movement | going down calls the owner's `stop()` (`UnitEntity`, `UnitEntity2D`): a move in progress ends where the unit falls |
| `CommandValidator` | a downed recipient is `recipient_downed`: no orders and no abilities through the validator. `AbilityRuntimeBridge.submit` called directly is not checked: a game that calls it checks `DownedComponent.is_entity_downed` first. It is dropped like a stale simulated recipient, so the rest of a selection still gets the order; an order with only downed recipients is refused |
| `AttackComponent` | `check_target` answers `attacker_downed` for a downed attacker, and `ProjectileAttackComponent.launch` fires nothing, with or without a target handle. A downed target can be attacked: the hit adds to the damage that finishes it |
| `TargetAcquisitionFeed` | a downed entity is left out of the target table unless `targetable_while_downed`; a downed unit gets IDLE (it stops chasing). Each decision is checked again as it is handed out, so an attack earlier in the same step that puts the attacker or the target down cancels it |
| `VisionManager` | with `counts_while_downed` off, a downed viewer sees nothing (it can still be seen) |
| `PopulationModule` | with `counts_while_downed` off and `DownedComponent.population` set, `set_counted(id, false)` takes the unit out of its team's numbers and the rescue puts it back. The host still `add`s and `remove`s it; a later `remove` subtracts nothing twice |
| `MatchRulesBridge` | with `counts_while_downed` off and `DownedComponent.match_rules` set, `report_downed` counts it as lost from the next `commit` (so a team whose last unit goes down is defeated) and `report_rescued` as alive again; its later `report_destroyed` changes no count |
| `ContainmentBridge` | a transport can load a downed unit (`enter`). The timer keeps running inside; with `DownedComponent.containment` set, no rescue while either end is contained. Its bleed-out reaches containment like any destruction |

Out of scope: animation, dragging and stretchers. Tests: `tests/csharp/DownedStateTest.cs` (down, bleed out, finished
off, rescued, continue and restart, two rescuers, the system events and kill credit, replay equality, population and
match rules, an unchanged model without rules), `tests/gdscript/test_downed_component.gd` (the node path: the same
cases plus a rescuer killed or ordered away, orders, attacks, acquisition, vision, containment). Demo:
`demo/downed/` (2D and 3D), a medic rescuing soldiers a turret put down.

## Area damage (#341)

Explosions, siege impacts and ground-target abilities share one path: find the entities in a shape, filter
them, apply a falloff, resolve damage for each, in a fixed order. Types are in
`addons/cohors/dotnet/Combat/AreaDamage.cs`; no Godot types, deterministic.

- **Request:** `AreaDamage.Apply(in AreaDamageRequest)`: attacker, attacker team, centre (ground plane: 2D
  x,y; 3D x,z), raw damage, `DamageTypeId`, an `AreaEffect`, and the centre's `Height` (3D y; 0 in 2D, #353). `AreaEffect` is the reusable part a
  projectile spec or an ability holds: `Radius` (0 = no area), `Shape` (`Circle`, the only one so far),
  `Falloff` (`None`, `Linear`, `Curve` with an `AreaFalloffCurve`), `Teams` (`EnemiesOnly` by default, or
  `All` for friendly fire), `TargetLayers` (a `TargetLayerMask`, all by default) and `MaxTargets` (0 = unlimited).
- **Targets:** an `IAreaTargetSource` gives the candidates (`CollectInCircle`, a broad phase that may
  over-report, for example a spatial index or `SimulationWorld.QueryCircle`) and their `TargetState`
  (`ITargetSource`), which decides. `AreaTargetTable` is the plain table form (a linear scan; small worlds,
  bridges and tests). A candidate counts when it is a live entity target, passes the team filter (`EnemiesOnly`
  spares every target whose team equals the attacker's team, the attacker included), is on an accepted layer, and its distance
  `d` satisfies `d² <= Radius²`: the edge is inside. `d` is 3D (#353): the ground distance and the difference
  between `TargetState.Height` and the request's `Height`. A ground blast does not reach an aircraft high above
  it, and an air burst reaches aircraft and only what is within `Radius` below. In 2D every height is 0, so the
  circle is on the ground. The broad phase stays a ground-plane circle; it only over-reports.
- **Extents (#447):** the ground part of `d` is measured to the nearest point of the target's `TargetState.Extent`
  (`TargetExtent.DistanceSquared`, the rule of [Target extents](#target-extents-380)), 0 when the centre lies
  inside it. The radius check, the falloff, the cap and `AreaDamageHit.Distance` all use it, so a blast on the wall
  of a building hits it like the soldier beside it. `AreaTargetTable`'s scan measures to the extent too; a source
  that knows centres only (a spatial index) is queried `AreaDamage.MaxTargetExtent` (the largest
  `TargetExtent.BoundingRadius`) beyond the radius. Without an extent nothing changes.
- **Falloff and rounding:** the raw amount for a target is `Damage × multiplier(d / Radius)`, rounded half
  away from zero once (a `decimal` product with the multiplier read to 7 significant digits, like
  `DamageTypeMatrix`). `Linear` is `1 - d / Radius` (full at the centre, 0 at the edge); a curve holds
  multipliers evenly spaced from the centre (first) to the edge (last), linearly interpolated, finite and
  >= 0. A target whose amount rounds to 0 is not hit. The resolver then rounds once for armor: falloff gives
  the raw damage, the resolver its effect on the target (as with attribute-evaluated attack damage).
- **Cap and order:** with `MaxTargets`, the nearest targets are kept (equal distances by `EntityId`). The
  kept targets are damaged in `EntityId` order, whatever order the source reported them in (duplicates once),
  each through one `DamageRequest` of kind `Area` to the `IProjectileDamageSink` the `AreaDamage` was built
  with: a `DamageSystem`, so `DamageSystem.Resolver` runs once per target and E-04 events follow.
- **Events:** `Apply` returns `AreaDamageResult(Hits, Applied)` and appends one `AreaDamageHit` (attacker,
  target, distance, raw, applied) per target to `HitEvents`, for presentation; drain with `ClearEvents`.
  A damage sink may apply area damage again (a chained explosion): nested calls are safe in C#.
- **Projectiles:** `ProjectileSpec.Blast` is an `AreaEffect`. A projectile with a blast hands its hit to the
  simulation's `IAreaDamageSink` (an `AreaDamage`; `new ProjectileSimulation(targets, damage, area)`): area
  damage around the impact point (the target's position, height included), measured to each target's extent,
  sparing the team given to `Spawn(..., sourceTeam)`. Spawning
  a blast without an area sink throws. See [projectiles.md](projectiles.md).
- **Abilities:** `AreaDamageEffect(area, targets, shape)` is an `IAbilityEffect` that applies
  `AbilityDefinition.Amount` of `DamageType` around the ability's target (at its height), sparing the caster's team. Build its
  `AreaDamage` over the same `DamageSystem`. Any other effect handler can call `AreaDamage.Apply` itself.
- **GDScript:** `AreaDamageBridge` holds an `AreaDamage` over a target table (`set_targets(ids, ground,
  teams, layers, heights)`; an empty `heights` is all 0; `set_target_extents(radii, sizes)` after it gives the
  targets their extents, as on `TargetAcquisitionBridge`) and a damage sink callable (`func(target, amount, source, damage_type: StringName) -> int`,
  usually `DamageableComponent.apply_damage(..., DamageSource.AREA)`). `apply(source, source_team, center,
  height, damage, damage_type, area)` returns the hits (`target`, `distance`, `raw`, `applied`). The area dictionary
  has `radius`, `falloff` (`"none"`, `"linear"`, `"curve"`), `curve` (`PackedFloat32Array`), `teams`
  (`"enemies"`, `"all"`), `target_layers` and `max_targets`; a bad one is a `push_error` and hits nothing.
  Calling `apply` from its own sink is refused: defer chained explosions. `ProjectileData.blast_*` exports
  describe a blast; `ProjectileSimulationBridge.set_area_damage(bridge)` routes blast hits to it.

Out of scope: shapes other than a circle, line of fire or cover between the centre and a target, and damage
over time. Tests: `tests/csharp/AreaDamageTest.cs`, `tests/gdscript/test_area_damage_bridge.gd`. Demo: the
combat demo's arcing shell splashes the target and its guards and spares the blue units beside them.

# Attack, targeting, and range (C-16, M6-02)

`AttackRules`, `AttackModel`, and `AttackSystem` (`addons/cohors/dotnet/Combat/`) decide whether an
attacker may hit a target and then apply damage through the damage model above. No Godot types, no clocks.

## Rules

- Check order: target dead, target friendly (same team, including the attacker itself), target layer,
  out of range, height, cooldown. A cooldown never hides an invalid target.
- **Target layers (#338):** an entity target's `TargetState.Layer` must be in the weapon's
  `AttackProfile.TargetLayers`, otherwise the attack fails with `target_layer` (before range, so a weapon
  never chases a target it can never hit). See [Target layers](#target-layers-338).
- **Range** is a ground-plane distance in world units (2D: x,y; 3D: x,z), compared as
  `dx² + dy² <= Range²`: a target exactly at `Range` is in range. It is measured from the attacker's position to
  the nearest point of the target's extent (#380, see [Target extents](#target-extents-380)); without an extent,
  to the target's position. The attacker's own size is not added.
- **3D height rule:** height does not change range. `AttackProfile.MaxHeightDifference` is infinite by
  default (ignored); when finite, `|Δheight|` above it fails with `height_out_of_range`.
- **Cooldown:** `AttackModel.Start()` after a landed attack, `Tick(delta)` with caller-supplied seconds.
  Refused attacks never start it.
- **Changing a weapon keeps the cooldown (#385):** setting `AttackModel.Profile` (or any weapon property of
  `AttackComponent`, which reconfigures its `AttackBridge`) keeps `CooldownRemaining`, so a damage buff or a
  range upgrade between two shots does not let the unit fire again at once. When the cooldown value itself
  changes, the remaining time is scaled by new / old: the fraction already waited stays the same (0.5 s left
  of 1 s becomes 1 s left of 2 s). A new cooldown of 0 makes the attacker ready; a change while ready changes
  nothing. With attributes, `AttackSystem.Tick(attacker, model, delta)` and `TryAttack` apply the same rule to
  the evaluated cooldown (`AttackModel.Rescale`), so a haste modifier mid-cooldown keeps the progress too.
  `AttackModel.ResetCooldown()` (`reset_cooldown()` on the bridge and the component) ends a cooldown on purpose.
- Failure reasons (the E-03 `ORDER_FAILED` `payload.reason`): `no_target`, `target_missing`,
  `target_dead`, `target_friendly`, `target_layer`, `out_of_range`, `height_out_of_range`, `on_cooldown`,
  `line_of_fire_blocked`, `line_of_fire_unavailable` (direct-fire weapons only, see below).
  `on_cooldown` is reported to the attacker but not published as an order failure.
- `AttackTarget` is a shared handle: it holds an `EntityId` (or a fixed point), never a copied position
  or health. The GDScript `AttackTarget` holds any `BaseEntity` (a unit or a building, #380) or a `Vector3`:
  `get_target_entity()` returns the entity, `get_target_unit()` only a `UnitEntity`. Every attacker or projectile holding the same instance resolves it through an
  `ITargetSource` on each check, so they all see the target move or die; `Retarget` switches all holders.
  A point target is range-checked only and cannot be damaged (projectile resolution is M6-03).
- These rules validate a target the game already chose. Choosing one is [target acquisition](#target-acquisition-and-stances-339).

## Target extents (#380)

A large target is reached from beside it, not from its centre. `TargetState.Extent` (`TargetExtent`) is the shape
a target occupies on the ground plane around its position: a `Radius` (a unit), a rectangle of half sizes
`HalfSize` aligned with the ground axes (a building footprint; `TargetExtent.Rectangle(size)` takes the full
size), or both (the rectangle grown by the radius). The default is a point, so content without an extent behaves
as before. Negative and non-finite sizes count as 0.

- **One rule:** `AttackRules.InRange(from, target, range)` compares the squared distance from `from` to
  `TargetState.NearestPoint(from)` (the attacker's own position when it stands inside the extent) with `range²`.
  `AttackRules.Check` (so `AttackSystem` and `AttackBridge`), `TargetAcquisition`'s scan, reach (leash) and
  attack decision, and `NearestTargetPriority` all use it.
- **Line of fire:** the segment ends at the nearest point (`AttackRules.LineOfFireSegment`). Endpoint cells are
  ignored (`LineOfFirePolicy.Default`), so a building whose cells are occluders does not block shots at itself.
- **Acquisition:** the spatial index stores centres, so `TargetAcquisition.MaxTargetExtent` (the largest
  `TargetExtent.BoundingRadius` among the targets) widens each scan query; the extent then filters by the edge.
  A chase (`StanceAction.Chase`) moves to the nearest point. `TargetAcquisitionBridge.set_target_extents(radii,
  sizes)`, called after `set_targets`, sets both.
- **Node entities:** `TargetExtents` (`features/combat/target_extents.gd`) reads an entity's `target_radius` and
  `target_size` (full width and depth); `BaseEntity` and `UnitEntity2D` export both. `AttackComponent`
  (`check_target`, `target_in_range`, `try_attack`) and `TargetAcquisitionFeed` pass them to `AttackBridge` and
  `TargetAcquisitionBridge`.
- **Area damage** (#447) measures its radius and falloff to the nearest point of the extent; see
  [Area damage](#area-damage-341). `AreaDamageBridge.set_target_extents(radii, sizes)` takes the same arrays.
- **Not covered:** abilities (`AbilityBridge`) and cover still measure to the target's position.
- **Tests:** `tests/csharp/TargetExtentTest.cs` (circle, rectangle, corners, inside, both, none, line of fire,
  acquisition, and the node and simulation paths giving the same answer over a grid of positions) and
  `tests/gdscript/test_attack_target_extent.gd` (3D and 2D components, a building held by an `AttackTarget`).

## Target layers (#338)

`TargetLayer` and `TargetLayerMask` (`addons/cohors/dotnet/Combat/TargetLayer.cs`; GDScript constants in
`features/combat/target_layers.gd`, class `TargetLayers`) say what kind of target an entity is and which
kinds a weapon may engage.

- **Ids are stable** (saved data and masks use them; never renumber): `ground` 0, `water` 1, `air` 2,
  `structure` 3. Ids 4-7 are reserved for the framework; ids 8 (`FirstGameLayer`) to 31 are game layers.
  An id of 32 or more has no bit and is never accepted.
- **A mask** has bit `1 << id` for every accepted layer. `AttackProfile.TargetLayers` defaults to `All`,
  so content without a mask is unaffected. From GDScript the mask is an `int` (`AttackComponent.target_layers`,
  an `@export_flags` with the four framework layers; `-1` or `TargetLayers.ALL` is every layer).
- **Where the layer comes from:** `TargetState.Layer` (an `ITargetSource` fills it; the default is ground).
  Node entities report theirs through `TargetLayers.of(node)`, which calls the entity's `get_target_layer()`
  and falls back to ground:

  | Entity | Layer |
  |---|---|
  | `UnitEntity` / `UnitEntity2D`, `NavigationProfile.domain == &"ground"` or no profile | `ground` |
  | `NavigationProfile.domain == &"water"` | `water` |
  | `NavigationProfile.domain == &"air"` | `air` |
  | any other domain (a game domain) | `ground`, unless the game overrides `get_target_layer()` |
  | `BuildingEntity` | `structure` |
  | any other node (no `get_target_layer()`) | `ground` |

- **Point targets** have no layer and are never refused by the mask.
- **Every path uses the same check:** `AttackSystem.TryAttack` and `AttackBridge.check` through
  `AttackRules.Check`; `ProjectileAttackComponent.launch` validates its `AttackTarget` through `check_attack_target`
  before spawning, so a projectile never flies at a target its weapon cannot engage. Abilities have their own
  mask (`AbilityDefinition.TargetLayers`, `AbilitySpec.TargetLayers`, the `target_layers` key of an
  `AbilityRuntimeBridge` definition, all defaulting to every layer): `Ability.TryUse` fails with
  `AbilityFailure.TargetLayer` and `AbilityRuntime` with `AbilityOutcome.TargetLayer` (`target_layer`), after the
  team rule and before range. `AbilityBridge` reads the target's `layer` key, `AbilityRuntimeBridge.set_target_states`
  takes the layer id as the sixth float per target.

Tests: `tests/csharp/TargetLayerTest.cs`, `tests/gdscript/test_attack_component.gd`,
`tests/gdscript/test_ability_runtime_bridge.gd`.

## Direct-fire line of fire (M8-08)

`LineOfFire` (`addons/cohors/dotnet/Combat/LineOfFire.cs`) is the authoritative answer to "is the
straight path from here to there free of occluders?". A unit that is visible may still be unshootable:
Fog of War, team and explored state are never inputs.

- **Opt-in:** only a weapon with `AttackProfile.RequiresLineOfFire` is checked. Melee and other
  weapons are unchanged. `AttackSystem.TryAttack` runs the check after dead/friendly/range/height/cooldown
  pass and before damage and cooldown start, so a refused shot costs nothing. A blocked shot fails
  with `line_of_fire_blocked`; a shot that cannot be checked (no `AttackSystem.Geometry` snapshot, invalid
  or out-of-bounds coordinates, an occluder of unknown height, e.g. a navigation-blocked cell) fails closed with `line_of_fire_unavailable`.
  `AttackSystem.LastLineOfFire` keeps the blocking cell of the last check. `AttackRules.CheckLineOfFire` is the
  rule, shared with the node path.
- **Node path (#351):** `AttackComponent.requires_line_of_fire` makes `check_target`/`try_attack` (and
  `ProjectileAttackComponent.launch` with an `AttackTarget`) run the same rule through `AttackBridge.check`, last,
  so a refused shot never starts the cooldown. The geometry is `AttackComponent.line_of_fire_geometry`: a
  `LineOfFireBridge` or an `EnvironmentGeometryRuntime` (its committed snapshot). None bound (or another type, or a
  runtime with no snapshot) fails closed with `line_of_fire_unavailable`, as `AttackSystem` does without
  `Geometry`. 3D uses the owner's and the target's `y`. 2D has no height axis, so both ends lie on the weapon's
  `line_of_fire_plane_height` (the `From2D` convention): an aircraft's weapon set above a ridge top fires over it,
  but a ground weapon cannot fire over it at that aircraft. Tests: `tests/gdscript/test_domains_matrix.gd`.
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
  snapshot in input order with no allocation and no engine call; `LineOfFireBridge.query_batch` is the one-call
  GDScript form (`Vector3(x, height, z)` points, packed outcome ints).
- **Validation, launch, impact:** this query is the pre-attack and launch-time check; `AttackSystem` runs it, and
  so does `ProjectileAttackComponent.launch` with an `AttackTarget` when the weapon `requires_line_of_fire`. A
  launch without an `AttackTarget` is not checked: the host calls the query itself. It is not an impact
  guarantee: `ProjectileSimulation` still resolves hits and damage by itself (3D distance to the target, #353),
  and a clear launch-time answer is not reused as a hit rule. Blockers or targets that move while a projectile
  flies need a future swept-collision step that re-queries per step. Ballistic arcs, penetration, cover and
  hit chance are out of scope.

Cost: [performance/line-of-fire/report.md](performance/line-of-fire/report.md) (about 2-3 us per pair in a Debug build, no allocation per query).

Demo: `demo/line_of_fire/line_of_fire_2d.tscn`, `line_of_fire_3d.tscn`. Tests: `tests/csharp/LineOfFireTest.cs`,
`tests/gdscript/test_line_of_fire.gd`.

## Target acquisition and stances (#339)

`TargetAcquisition` (`addons/cohors/dotnet/Combat/TargetAcquisition.cs`) chooses a target for a unit without an
order; `AttackSystem` / `AttackBridge` then validate and resolve the attack as usual. Pure managed code: no Godot
types, no clocks, no randomness.

- **Scan (`Acquire`):** candidates are the ids `ISpatialIndex.QueryRadius` returns within the radius of the
  attacker (edge inclusive, the attacker excluded). A capped answer (more matches than `MaxResults`) is repeated
  with the cap raised to the total and then restored, so a friendly crowd never hides an enemy; size the index's
  `MaxResults` to your density to avoid the second query. A candidate counts when the `ITargetSource` reports a
  live entity (`TargetState.Alive`, `IsEntity`) of another team, on a layer of the weapon's
  `AttackProfile.TargetLayers`, that the attacker's team sees (`ITeamVisibility`). Distances use the source's
  positions, measured to the nearest point of each target's extent (#380); the query reaches
  `MaxTargetExtent` farther so a large target whose edge is in the radius is found.
- **Visibility:** `VisionBackendVisibility` reads `IVisionBackend.IsEntityVisible` (the state of its last
  `Compute`, so one snapshot per tick); `TeamVisibility.All` is for games without fog. Nothing is acquired, or
  kept, through fog or walls. `TargetAcquisitionBridge` starts with `TeamVisibility.None` (fails closed).
- **Priority:** `ITargetPriority.Compare` is a total order over `TargetCandidate` (id, state, squared distance).
  The default `NearestTargetPriority` is nearest first, equal distances by packed `EntityId` ascending, so the
  pick never depends on the order the index or the table reports candidates in.
- **Stances (`UnitStanceState.Stance`):** `Aggressive` scans `AcquisitionRadius` (0 = weapon range) and keeps a
  target within `Leash` + weapon range of the anchor; `Defensive` scans its weapon range and keeps a target within
  `DefensiveLeash` + weapon range of the anchor; `Hold` scans and keeps targets within weapon range of where it
  stands and never moves; `Passive` never acquires and ignores attackers. Changing the stance drops the target.
- **Anchor:** where the leash is measured from and where the unit returns to. The host sets it with `SetAnchor`
  when an order ends; without one, the first update anchors at the unit's position. A unit that drops a target
  away from its anchor (farther than `ReturnTolerance`, 0.5 by default) returns (`StanceAction.Return`) until it
  is back; `Hold` never returns.
- **Retarget rule (`Update`):** the current target is kept while it passes the filters and stays within reach,
  even when a better one arrives. Without a target the unit scans only on its scan ticks,
  `(tick + EntityId.Index) % ScanIntervalTicks == 0` (10 by default: three scans a second at 30 Hz), which
  spreads the scans of many units over the interval. A reported attacker (`NotifyAttacked`) is taken at the next
  update, without waiting for a scan tick, when the unit has no target and the attacker passes the same filters
  and reach (return fire).
- **Decision:** `StanceDecision(Target, Action, MoveTo)`: `Attack` when the target is within weapon range (the
  same `AttackRules.InRange` rule as the attack check, to the edge of its extent), `Chase` toward the target's
  nearest point otherwise, `Return` to the anchor,
  or `Idle`. The host moves the unit and calls the attack path; acquisition never moves or damages anything.
- **GDScript:** `TargetAcquisitionBridge` holds the target table (`set_targets`, the same arrays as
  `AreaDamageBridge`, then `set_target_extents`, #380), a spatial hash and the state of every unit (`set_unit(id, settings)`); `step(tick)` updates
  every unit in packed `EntityId` order in one call and returns parallel arrays. `UnitStances` holds the stance and
  action values. The combat demo drives red's guards (hold) and a sentry (aggressive) with it.
- **Node entities:** `AttackComponent.stance` (`UnitStances.Stance`, `PASSIVE` by default, so existing content
  never acquires) and `acquisition_radius`, `leash`, `defensive_leash`, plus `AttackComponent.acquisition`, a
  `TargetAcquisitionFeed` (`features/combat/target_acquisition_feed.gd`). The host calls
  `feed.step(entities, tick)` once per tick: it publishes every entity node with an `EntityId` and a live
  `DamageableComponent`, registers the components under their owner's current id, runs one bridge step and
  calls `follow_acquisition` on each component. The component emits `target_acquired` when its target changes,
  attacks an `ATTACK` target the rules accept now (`try_attack`; `MeleeAttackComponent.attack`;
  `ProjectileAttackComponent` launches into its `projectile_simulation`), and leaves movement to the host:
  `acquisition_move_requested(ground, target)` for a chase (follow `target`) or a return (`target` null), emitted
  when the action or target changes, and `acquisition_stopped`. Changing `stance` emits `stance_changed`, and a
  switch to passive that drops the acquired target emits `target_acquired(null)` (#413). A successful `try_attack` on a unit whose
  component has a feed reports the hit (`notify_attacked`), so the victim returns fire. Attack-move (#340) builds
  on this path.

### Attack-move and hold orders (#340)

`UnitStanceState.OrderMode` (`UnitOrderMode`) says which order the unit carries out; it overrides the stance until
it ends, and `EffectiveStance` is what `Update` applies:

- `None`: the stance decides (no order, or an order without engagement rules).
- `AttackMove`: acquire as `Aggressive`, whatever the stance (a passive unit on attack-move engages too). While it
  has no target the anchor follows the unit, so the leash is measured from where it leaves its route, and a dropped
  chase never returns: `Idle` means "go on with the route".
- `Hold`: act as the `Hold` stance (fire in weapon range, never move) until the next order.

Changing the mode drops the target and the anchor, so the next update anchors where the unit stands. The stance
itself is kept and comes back when the order ends. `AttackMoveDriver` sets the mode from a simulated unit's active
order and turns attack-move decisions into world `Engage` / `Resume` commands ([orders.md](orders.md#attack-move-and-hold-position-340));
`TargetAcquisitionBridge.set_order_mode(id, UnitStances.Order.*)` is the GDScript face for Node hosts.

Tests: `tests/csharp/TargetAcquisitionTest.cs` (nearest and ties, filters, layers, fog and walls, pluggable priority,
capped queries, retarget rule and scan ticks, the four stances, determinism),
`tests/gdscript/test_target_acquisition_bridge.gd`, `tests/gdscript/test_attack_component_acquisition.gd` (two 3D node
units: an idle aggressive unit engages an enemy that walks into range, chase, return, passive default, return
fire), and the combat demo smoke test.

**Scan budget (local benchmark, not CI).** `target_acquisition` ([benchmarks.md](benchmarks.md)): 2,000 aggressive
units (1,000 per team) at one unit per 64 square units, a 30-unit acquisition radius (about 44 candidates per
scan) and an index `MaxResults` of 128; every 25th tick every unit loses its target. On the 6-vCPU build VM (not
the reference hardware), headless, 1,900+ ticks: keeping targets costs 0.80 ms per tick (p50) for all 2,000 units;
with the default scan interval of 10 the re-scan ticks after a mass target loss cost 3.7 ms (p95, about 200 scans
of ~18 µs); scanning every tick instead spikes to 29 ms (p99) when all 2,000 units re-scan at once. With the
index's default `MaxResults` (32, below the candidate count) every scan queries twice and the re-scan ticks
cost about 25-35 % more (4.7 ms p95, 40 ms p99).

## Entry points

| Entity | Entry point | Events |
|---|---|---|
| Simulation entity | `AttackSystem.TryAttack(attackerId, state, model, target)` | `AttackStarted`, `AttackCompleted`, `AttackFailed` buffers, plus the damage model's `DamageApplied`/`EntityDestroyed` (E-04) |
| Node entity | `AttackComponent.try_attack(target)` (`MeleeAttackComponent.attack`) via `AttackBridge` | `ORDER_FAILED` on the component's `event_channel`; damage through the target's `DamageableComponent` |
| Node entity, ranged | `ProjectileAttackComponent.launch(simulation, target_id, target)` spawns through `ProjectileSimulationBridge`; an optional `AttackTarget` (which must hold an entity, a unit or a building; point handles are refused) is validated by the same `AttackBridge` rules | `projectile_launched(id)`; hits, timeouts and the damage sink are in [projectiles.md](projectiles.md). The host must provide targets (`set_targets`) and call `set_damage_sink` with a bound method (`func(target, amount, source, damage_type) -> int`; a lambda is refused, #492); without a sink a hit applies zero damage |

`attack_failed(reason)` and `applied_damage(damage)` / `projectile_launched(id)` signals remain for
one milestone. Tests: `tests/csharp/AttackSystemTest.cs`, `tests/gdscript/test_attack_component.gd`.
`attack_performed(target, applied)` fires after every successful `try_attack`, for presentation hooks.

## Combat effects (#314)

`CombatFx3D` and the lighter `CombatFx2D` (`features/combat/presentation/`) are the reusable visual feedback
for combat: a muzzle flash at the attacker, a tracer for hitscan attacks, impact sparks, a destruction burst
(3D adds one light flash that fades in 0.2 s), and looping smoke on entities below `smoke_threshold` (35%).
They are presentation only: they read events and entities and never touch health, damage or the simulation.
The shared logic is `CombatFxCore`.

- **Driven by events.** `combat_channel` (E-04): `DAMAGE_APPLIED` plays an impact and starts smoke below the
  threshold, `ENTITY_DESTROYED` a destruction burst and stops the smoke. `watch(component)` connects an
  `AttackComponent` (`attack_performed`: muzzle and tracer) or a `ProjectileAttackComponent`
  (`projectile_launched`: muzzle); melee plays nothing extra. `bind_projectiles(presenter)` puffs on
  projectile misses (hits are left to `DAMAGE_APPLIED`). Hosts that run attacks themselves call
  `on_attack(attacker_id, target_id, hitscan)`.
- **Pooled.** Every node is made in `_ready`: `max_bursts` (48) per burst kind and `max_smoke` (16). Playing
  restarts a free slot, or the oldest one when the pool is full; nothing is created during play. Smoke follows
  its entity and stops when it is back at or above the threshold (repair emits no event, so the at most
  `max_smoke` smoking entities are read each frame), dies, or leaves the tree.
- **Fog-aware.** With `vision` set, an effect sits on the vision cell under its position and shows only when
  the local team (`vision.observing_team`) sees that cell, or when it belongs to the local team (an impact,
  burst or smoke belongs to the entity hit; a muzzle flash or tracer to the attacker). The check is one O(1)
  `VisionGrid.is_visible` lookup when the effect starts, and again for live effects when `vision_changed`
  reports a change for the local team, never per frame. Positions must then be in the vision plane, so keep
  the presenter untransformed.
- **Entities.** IDs resolve through `core.resolve` (defaults to `registry.resolve`) and place through
  `core.position_of` (defaults to the global position). Any `DamageableComponent` owner works.
- **Look (#330).** Sparks, fire and smoke draw one soft round texture, `CombatFxCore.soft_disc()`: a 64 px
  white disc with a radial alpha falloff, generated in memory (no asset) once per presenter when it builds its
  pools and shared by all its emitters. 3D draws it on alpha-blended particle billboards, 2D as the
  `CPUParticles2D` texture. The colour ramps tint it, and `CombatFxCore.ramp` forces the last colour's alpha to
  0, so particles fade out instead of popping.

- **Custom scenes (#376).** Each kind has an optional `PackedScene` export on both presenters:
  `muzzle_scene`, `tracer_scene`, `impact_scene`, `destruction_scene`, `smoke_scene`. Empty keeps the
  built-in look; a set scene replaces it for that kind and keeps the pools, the fog checks and the events.
  Each slot instantiates the scene once, in `_ready` when the pools are built, under a holder node that is
  placed at the effect, scaled by `effect_scale` and hidden in fog; nothing is instantiated during play.
  A new slot is idle (#438): its particle nodes are stopped before it enters the tree (`emitting` is true by
  default on Godot's particle nodes), and its holder stays hidden until the slot is first played, so a scene
  that starts itself in `_ready` shows nothing either.
  The contract:
  - The root is a `Node3D` (`CombatFx3D`) or `Node2D` (`CombatFx2D`). Another root is reported once per
    kind with `push_error` and the kind keeps its built-in look, the destruction light flash included.
  - Playing calls the root's `play()` when it has one; otherwise every particle node in the scene
    (`GPUParticles*`, `CPUParticles*`, the root included, collected once per slot) restarts.
  - Stopping (the slot's duration ran out, or the smoke's entity healed, died or left) calls `stop()` when
    the root has it; otherwise the particles stop emitting and the live ones finish.
  - A tracer scene is modelled one unit long along Z (3D) or X (2D), centred on the origin: its holder sits
    between the two ends, faces the target, is stretched to the distance and is `effect_scale` wide, and is
    hidden when the tracer stops. A smoke scene should emit until it is stopped. A custom destruction scene
    gets no built-in light flash.
  - `durations` (the default is `CombatFxCore.DURATIONS`: 0.12, 0.08, 0.4 and 1.2 s) sets how long a slot
    of each burst kind (muzzle, tracer, impact, destruction) stays busy, so a longer scene is not reused or
    stopped early. A scene shorter than its duration simply ends; one longer is cut by the stop.
  - `effect_scale` sizes the effects: 2D, as before, in local units per world unit; 3D (new, default 1) as a
    factor on the built-in emitters and on the holder of a custom scene.

  A scene with its own animation and lights, driven through `play()` and `stop()`:

  ```gdscript
  # big_explosion.gd, the root script of big_explosion.tscn (Node3D with an AnimationPlayer and particles)
  extends Node3D

  func play() -> void:
  	$AnimationPlayer.stop()
  	$AnimationPlayer.play(&"explode")  # restarts the particles and fades the light itself

  func stop() -> void:
  	$Smoke.emitting = false  # let the last smoke drift away
  ```

  ```gdscript
  var fx := CombatFx3D.new()
  fx.destruction_scene = preload("res://effects/big_explosion.tscn")
  fx.durations[CombatFxCore.Kind.DESTRUCTION] = 2.5  # the animation runs 2.5 s
  fx.impact_scene = preload("res://effects/sparks.tscn")  # plain particles: restarted on every hit
  add_child(fx)  # every scene is instantiated here, max_bursts per kind
  ```

  A scene from an effect pack that is only particles needs no script. Picking a scene per event (for
  example by `payload.damage_type`) is not part of this: one scene serves a kind.

Demo: `demo/combat/` (its `effects` export turns them off; its destruction burst is its own scene,
`demo/combat/effects/`). Tests: `tests/gdscript/test_combat_fx.gd`.

## Battlefield marks (#377)

`BattlefieldMarks3D` and `BattlefieldMarks2D` (`features/combat/presentation/`) show what happened on the
battlefield after the combat effects are gone: a destroyed entity throws debris that flies out, lands and
fades, and leaves a ground mark (scorch, crater, stain) that fades much later. The shared logic is
`BattlefieldMarksCore`. The concept follows the reviewed asset-store addons (pre-baked pieces, one burst per
object, scorch decals); none of their code is used, because they rely on rigid bodies and on creating and
freeing nodes per event.

- **Presentation only.** No physics bodies and no collision: pieces follow a ballistic path computed by the
  core and stop on the ground height (`ground_y`, or `core.ground_height` for terrain). Nothing reaches
  navigation, vision or the simulation, and the piece motion has its own `RandomNumberGenerator`, so the global
  one is not consumed. The combat demo plays tick for tick the same with the marks on and off
  (`test_combat_demo.gd`).
- **Driven by `ENTITY_DESTROYED`** on the same E-04 channel as `CombatFx*`. `core.burst(profile, team, at)`
  and `core.mark(profile, team, at)` play one directly.
- **`DebrisProfile`.** One Resource per entity kind: piece meshes (3D) or textures (2D), used in turn, their
  material or tint, count, size, speed, the area they start from (`spread`, a radius around the entity, and
  `start_height`, for a building's footprint and height; both 0 by default), how long they lie and fade, and
  the mark's texture, colour, size and lifetime. The core finds it with `core.profile_of`, by default the entity's `debris_profile` property. An
  entity without one leaves nothing; `count` 0 leaves no pieces and `mark_size` 0 no mark.
- **Pooled.** Every node is made in `_ready`: `max_debris` (24) bursts of `max_pieces` (12) pieces, and
  `max_marks` (64) marks; the piece states are packed arrays of the same size. A new burst or mark takes a free
  slot or the oldest one. Pieces on the ground and marks before their fade cost nothing per frame.
- **Fog.** The rule is `CombatFxFog`, now shared with `CombatFxCore` (`is_seen`: the cell is visible or the
  effect is the local team's). New debris and marks in a hidden cell are not shown; live debris is re-checked
  on `vision_changed` like any combat effect. A mark, once seen, stays shown while its cell is explored
  (`is_explored`), so the ground keeps its history under the fog; a mark made in the fog shows the first time
  its cell is seen. The history is kept per observing team, and a change of `vision.observing_team` (which
  emits no `vision_changed`) re-checks every live burst and mark at the next frame.
- **Drawing.** 3D: `MeshInstance3D` pieces (a box when the profile has no mesh) that fade with
  `GeometryInstance3D.transparency` and shrink while they fade (the Mobile renderer ignores transparency), and `Decal` marks that project onto what lies within `mark_depth` of the
  ground, limited to `mark_cull_mask`, so they need the Forward+ or Mobile renderer. 2D: `Sprite2D` pieces,
  lifted up the screen by their height while they fly, over `Sprite2D` marks; by default an entity's global
  position is brought into the presenter's space, so effects stay on the entity under a scaled parent; the default mark texture is
  `CombatFxCore.soft_disc()` tinted by `mark_color`.
- **Cost.** With 50 deaths every second and full pools, about 0.46 ms (3D) and 0.51 ms (2D) of CPU per 1/60 s
  tick at p50 on the shared VM, headless, and about 0.15 ms per death on average; see [performance/battlefield-marks](performance/battlefield-marks/report.md).

Out of scope: real mesh fracture, rubble that blocks movement, salvageable wrecks (`AddSalvage` covers the
economy side). Demo: `demo/combat/` (its `marks` export turns them off). Tests:
`tests/gdscript/test_battlefield_marks.gd`.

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
  an `EffectId`, an `Amount`, and a `DamageType` (a `DamageTypeId` value, 0 = untyped; #337).
- `Ability.TryUse` checks cooldown, target existence, liveness, team rule, target layer
  (`AbilityDefinition.TargetLayers`, #338), then range (inclusive).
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
  cooldown, charges, target kind, target exists/alive/team rule/target layer, range (inclusive; `Range <= 0` is unlimited), cost.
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
  target table per tick (`set_target_states`: x, y, height, team, alive, target-layer id per target) and returns results as one array (`drain_results`). The handler runs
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

GDScript uses the same contract through `CoverBridge` (`configure`, `set_elevation`, `set_occluder`,
`clear_occluder`, `set_terrain_tag`, `commit`, `query`, `get_terrain_facts`), which owns a publisher; edits are
staged until `commit()`. It returns Dictionaries of the same fields (terrain tag as an int).
Tests: `tests/csharp/CoverQueryTest.cs` (including two game policies over the same facts),
`tests/gdscript/test_cover_bridge.gd`.

## Positions in cover (#452)

`CoverQuery` answers how exposed a target is; `addons/cohors/dotnet/Combat/CoverPositions.cs` answers where a unit
should stand. It is a query over the same `ICoverGeometry`, plus plain reservation state. Facts, not balance: it
returns exposures and distances, and the weights that rank them are the caller's.

- `CoverPositionFinder.Find(geometry, walk, reservations, CoverPositionRequest, threats, results, out count)`: the
  best candidates, best first, at most `MaxCandidates`. A request has the unit (`EntityId`), its ground position, a
  search radius (walking distance), `CoverHeight` and `UnitRadius` (the body to hide, fed to `CoverQuery` from every
  threat), an optional target (`HasTarget`, ground, height, `WeaponRange`, plus `FireHeight`), and
  `CoverPositionWeights` (exposure, walk distance, target distance). A `CoverThreat` is a ground position and an
  absolute height. A `CoverCandidate` has the cell, its centre, its ground elevation, the worst exposure over the
  threats, the walking distance, the distance to the target and the score.
- **Reach:** Dijkstra from the unit's cell over `walk`, the `NavigationWorld` of the unit's movement domain (same
  layout as the geometry): eight neighbours, no corner cutting, steps of one cell (√2 diagonally), bounded by the
  radius. Only walkable cells are candidates; navigation cost multipliers are not read.
- **Exposure:** `CoverQuery.Evaluate` from each threat to the candidate's centre at its ground elevation plus
  `CoverHeight`; the candidate keeps the worst. No threats: exposure 0.
- **Target:** a candidate must be within `WeaponRange` of the target and have a clear centre ray (`CoverQuery`
  exposure > 0) from its elevation plus `FireHeight` to the target height. With a low wall (top between the two
  heights) this is "hidden when crouched, can see when peeking"; Cohors has no stances, the heights are the caller's.
- **Score** = exposure weight × exposure + walk weight × walking distance + target weight × target distance; lower
  is better, a negative weight prefers the larger value. `CoverPositionWeights.Default` is exposure alone.
- **Order and determinism:** ascending score, then walking distance, then cell (y, then x). Candidates are scored in
  order of their lower bound (exposure at its best) and the search stops once no unscored cell can beat the last kept
  one; a candidate stops tracing threats once its score already loses. The result equals a full scan
  (`PruningMatchesAFullScan`). No randomness, no wall clock.
- **Reservations:** `CoverReservations` holds at most one cell per entity and one entity per cell. `TryClaim` by the
  same entity replaces its old claim (a new order); `Release` frees it. `Find` skips cells another entity holds,
  never the unit's own.
- **Re-check:** `CoverPositionFinder.CheckClaim(geometry, walk, claim, threats, maxExposure)` re-traces the claimed
  cell against the present threats: one `CoverQuery` per threat. `Protects` is exposure ≤ `maxExposure`. A threat on
  the flank or a removed occluder (a new snapshot after `Commit()`) raises the exposure, so the unit knows to move.
- **Batch:** `CoverPositionScheduler` queues one request per unit (a second one replaces it in place) and
  `Process(geometry, reservations, threats, budget, output)` runs at most `budget` of them in queue order. Each search
  claims its best cell before the next runs, so two units never get the same one; the rest stay queued.
- **Status:** non-finite input is `InvalidInput`; a unit, threat or target outside the grid is `OutOfBounds`.

GDScript uses `CoverBridge`: `find_positions(request: Dictionary)` (keys `entity`, `position`, `radius`, `threats`,
`threat_heights`, `cover_height`, `fire_height`, `unit_radius`, `target`, `target_height`, `weapon_range`,
`max_candidates`, `exposure_weight`, `walk_weight`, `target_weight`, `domain`, `claim`), `claim`, `release`,
`get_claim`, `get_claimant`, `get_claim_count`, `check_claim(entity, threats, heights, max_exposure)`,
`submit(request)`, `process(threats, heights, budget)`, `get_pending_count`. Walkability of the `ground` domain is
the bridge's own grid (`set_blocked`, which also makes the cell a wall of unknown height unless `set_occluder` gives
it a top); other domains are bound with `set_domain_grid(domain, NavigationGridResource)` (same layout).
`bind_events(channel)` releases an entity's claim and drops its queued search on `entity_destroyed`,
`entity_despawned` and `order_issued` (so submit a cover search after the order event that asks for it).

Cost: [performance/cover-positions/report.md](performance/cover-positions/report.md). With 200 units and 20 threats a
search costs about 1.5 ms (optimized build; 8 ms in the Debug test build), nearly all of it in `CoverQuery` rays, and
a claim check about 0.3 ms: spread the searches with the scheduler's budget. Demo: `demo/cover_positions/`. Tests:
`tests/csharp/CoverPositionsTest.cs`, `tests/gdscript/test_cover_positions.gd`,
`tests/gdscript/test_cover_positions_demo.gd`.

# Suppression from incoming fire (#453)

Suppression makes covering fire and flanking worth doing: shots that land near a unit slow it down and spoil
its fire, even when they do not hurt it. Cohors keeps the number and the thresholds; what being suppressed
does is a status effect the game defines. Morale, retreat and surrender are out of scope.

## Contract (`addons/cohors/dotnet/Combat/Suppression*.cs`)

- `SuppressionField` (pure C#, no Godot types): `Track(id, team, resistance)`, `Untrack(id)`,
  `SetPosition(id, Vector3)`, `SetResistance`, `AddThreshold(name, enter, exit)`, `Apply(in FireReport)`,
  `Step(dt)`, `ValueOf(id)`, `IsIn(id, threshold)`, and the queued `Events` (`SuppressionEvent`: entity,
  threshold index, entered or left). `RecoveryDelay` (2 s), `RecoveryRate` (0.25 per second),
  `CountsFriendlyFire` (off) and the optional `HitModifier` (`ISuppressionHitModifier`) configure it.
- `FireReport`: source, source team, target (invalid for an impact without one), impact point in simulation
  space (x, z ground, y height; 2D passes (x, 0, y)), amount and radius.
- `ISuppressionSink`: where reports go. `ProjectileSimulation.Suppression` is one; a projectile whose
  `ProjectileSpec.Suppression` is above 0 reports its end there, after its damage. `Step` collects the reports
  and sends them once every projectile has advanced, so a handler that steps again, spawns or cancels does not
  disturb the step; a step started from a handler sends its reports after the waiting ones. Each report goes to
  the sink that was set when its projectile ended, even if `Suppression` changes before it is sent. No report of
  a projectile that ended is lost: if the damage sink throws, `States` is still rebuilt and the waiting reports
  go out with the next send (the enclosing step's when a caller catches a nested step's failure, otherwise the
  next `Step`'s); if a suppression sink throws, the other reports are still sent and the exception follows them.
  Since reports go out after the loop, a suppression handler cannot cancel a projectile that hits later in the
  same step; it can still cancel the ones in flight.
- `SuppressionBridge` is the GDScript handle: it owns a field, applies and removes the threshold effects
  through a `StatusEffectBridge`, and emits `threshold_entered` / `threshold_exited` after them (before them when
  the fire comes from a status effect signal handler, see Effects below).

## Semantics

- **Opt-in.** Only tracked entities have a value; an untracked one reads 0 and is never suppressed. A weapon
  amount of 0 (the default of `AttackComponent.suppression` and `ProjectileData.suppression`) reports nothing,
  so a game that configures nothing gets the same results as before.
- **Sources.** A report adds `amount × resistance × hit multiplier` (capped at 1) to its target and to every
  other entity within `radius` of the impact, measured in 3D with the edge inside, each once. A direct attack
  (`AttackComponent.try_attack`) is a shot at its target at the target's position. A projectile reports when it
  ends: a hit is a shot at its target; a timeout, a lost target or a refused layer is an impact where it
  stopped (a near miss). A blast spawned with `ProjectileData.spawn` suppresses within the larger of
  `suppression_radius` and `blast_radius`; the simulation itself reports `ProjectileSpec.SuppressionRadius`, so a
  C# `ProjectileSpec` with a blast and `SuppressionRadius = 0` suppresses its target only. Every report restarts
  the entity's recovery delay.
- **Teams.** Fire from the entity's own team is ignored unless `CountsFriendlyFire`; team -1 (none) on either
  side is always enemy fire. The source never suppresses itself.
- **Resistance** is per entity: 1 takes every hit in full, 0 is immune (vehicles, buildings; or leave them
  untracked). The **hit multiplier** is the game's, called for each entity a report reaches after the team and
  resistance checks, for example from `CoverBridge` exposure; 0 or less leaves the entity untouched. From
  GDScript it must be a bound method (a lambda does not survive on the C# side and is refused). It may track or
  untrack entities: the report goes on over the entities tracked when it started, and one untracked meanwhile
  gets nothing (no value, no event).
- **Recovery.** `Step(dt)` adds `dt` to the time since the last report; only the part past `RecoveryDelay`
  recovers, at `RecoveryRate` per second, down to 0.
- **Thresholds and hysteresis.** A threshold has `0 < enter <= 1` and `0 <= exit < enter`. An entity enters it
  when a report takes its value to `enter` or above, and leaves it when recovery takes the value to `exit` or
  below, so a value between the two keeps the current state. Untracking (death: `entities_destroyed`) leaves
  every threshold. Events are in `EntityId` order, then threshold order; `entities_destroyed` untracks its batch
  in `EntityId` order too, whatever order it is given.
- **Effects.** A threshold may name a status effect: the bridge applies it on entry (source invalid) and removes
  that instance on exit, before the signal, through the `StatusEffectBridge` that applied it (even if
  `set_status_effects` changed since). Only an instance suppression started or replaced is held: when the effect
  was already on the entity (`Refreshed`, `RejectedStacking`), it is the game's and stays on exit. Two thresholds
  cannot name the same effect (`add_threshold` refuses the second): one instance cannot be held twice. Fire
  reported from a status effect signal handler gets its application queued by that bridge: the entry signal comes
  first, the effect starts when the status effect handlers return, and it is removed at once if the entity left
  the threshold before then. A removal is queued the same way, so `threshold_exited` comes while the effect is
  still active. When the entity leaves and enters again before the queued application runs, the newer entry
  takes over the instance the older one started. `StatusEffectBridge.configure` ends the effects held through it;
  each held record carries the bridge's configuration (`Generation`), so suppression never removes an instance
  of a later configuration that reuses the ID. An entity still in a threshold then has no effect until it leaves
  and enters the threshold again: more fire while it stays in does not apply it. Give it `DurationTicks = 0` so only suppression ends it. When the
  host also reports the death to the `StatusEffectBridge`, the effect ends there (TargetDestroyed) and the
  bridge's removal is a no-op.
- **Determinism.** No clocks or randomness; reports and steps visit entities in `EntityId` order. Step the
  bridge on the fixed tick, with the same `dt` the rest of the simulation uses.
- **Cost.** A report checks every tracked entity (no broad phase), so it grows with tracked entities × reports
  per tick.

Demo: `demo/suppression/` (a blue line pins an advancing red group; space ceases fire). Tests:
`tests/gdscript/test_suppression_bridge.gd`, `tests/gdscript/test_suppression_demo.gd`.
