# Projectiles (C-16, M6-03)

Hit resolution is simulation logic. The visible projectile is presentation: it follows simulation
state by ID and never applies damage.

## Simulation

`ProjectileSimulation` (`addons/cohors/dotnet/Combat/ProjectileSimulation.cs`) is pure managed code with
no Godot types and no Node references. A projectile is data, `ProjectileSpec`:

| Field | Meaning |
|---|---|
| `Motion` | `Instant` resolves on its first step; `Travelling` homes on the target in a straight 3D line; `Arcing` homes along the ground with a simulated parabolic height of `ArcHeight` |
| `Speed` | units per second: along the 3D path for `Travelling`, along the ground plane for `Arcing` |
| `HitRadius`, `Lifetime`, `Damage` | 3D hit distance, seconds before timeout (0 = never), amount sent to the damage model |
| `ArcHeight` | `Arcing` only: the peak above the line from the launch height to the target's height |
| `DamageType` | the `DamageTypeId` sent with the hit (#337); untyped by default |
| `Blast` | an `AreaEffect` (#341): with a radius above 0 the hit is area damage around the impact point; none by default |
| `TargetLayers` | the `TargetLayerMask` the projectile may hit (#338), usually the weapon's; every layer by default |

There is one class for all three kinds. Rules, applied each `Step(dt)` in spawn order:

1. If the target is no longer in the `IProjectileTargetView`, the projectile ends as `TargetLost`. No damage.
2. If the target's `TargetLayer` is not in `TargetLayers`, it ends as `TargetLayer` (#338). No damage. The layer
   is read every step, so an aircraft that lands under a projectile from an anti-air gun is not damaged.
3. It moves (positions are simulation space: `X`, `Z` ground plane, `Y` height):
   - `Instant` reaches the target at once.
   - `Travelling` moves `Speed × dt` along the straight 3D line to the target's current position, so it climbs
     to an aircraft or drops to a unit below a cliff.
   - `Arcing` moves `Speed × dt` along the ground towards the target. Its height is the launch height blended
     to the target's height by ground progress, plus `ArcHeight × 4p(1 - p)` (`p` = progress), so the arc
     comes down on the target, at the target's height, at the end of its ground path.
4. If the segment it moved along this step comes within `HitRadius` of the target's position (3D, height
   included), or the step reaches the target, the projectile snaps onto the target and ends as `Hit`, handing
   `Damage` to the `IProjectileDamageSink`. A fast projectile cannot tunnel. With a `Blast`, the hit goes to
   the `IAreaDamageSink` instead: area damage centred on the impact point (the target's position, height
   included; distances reach each target's extent, #447), sparing the `sourceTeam` given to `Spawn` (unless the blast hits all teams). The event's
   `Applied` is the total over every target. See [combat.md](combat.md#area-damage-341).
5. Otherwise, if its age reached `Lifetime`, it ends as `Timeout`. No damage.

Hits resolve in 3D (#353). A shot under an aircraft is not on it: within `HitRadius` on the ground plane but
8 m below, it keeps climbing, and times out if its lifetime runs out first. An arcing shell hits where its arc
comes down, not where it crosses the target on the ground: while it is high on its arc it is out of `HitRadius`,
even within `HitRadius` of the target on the ground. A 2D world keeps every height at 0 and resolves on the plane, so 2D and a 3D world raised
by one height resolve identically. Spawning never applies damage; only a hit does, and only through the sink.

Targets are read through `IProjectileTargetView.TryGetTarget(id, out position, out layer)` by `EntityId` (a
snapshot or a table, never a Node), so any number of projectiles share one target reference and all see it
move, change layer or die. The view is only as fresh as the host makes it: a target killed during a `Step`
stays visible to later projectiles in that step, and they report `Hit` if they are within hit distance of its last known position, until the host updates the snapshot
or table (for example from the damage sink). Damage leaves through
`IProjectileDamageSink.Apply(in DamageRequest)`: one `Projectile` request with the spec's raw `Damage` and
`DamageType` (#337, untyped by default). The host wires it to the damage model: a `DamageSystem` (which
implements the sink and resolves the request once, see [combat.md](combat.md)), or a Node entity's
`DamageableComponent`.

Each end of flight appends a `ProjectileEvent` (outcome, projectile, source, target, position, applied) that
presentation uses for effects. `States` lists live projectiles with this and the previous tick position,
height and arc included.
Deterministic: no clocks, no randomness. Projectile IDs come from their own allocator, so bind them only in
projectile bindings, not next to unit IDs.

## Line of fire

Projectile hit resolution does not consult obstruction. A direct-fire weapon is validated before launch by
the line-of-fire query (see [combat.md](combat.md#direct-fire-line-of-fire-m8-08)); that clear answer is a
launch-time check, not an impact rule. `AttackSystem` runs it for attacks. On the node path (#351),
`ProjectileAttackComponent.launch` checks its `AttackTarget` with `check_attack_target`, which applies the
component's `requires_line_of_fire` against `line_of_fire_geometry` (failing closed with
`line_of_fire_unavailable` when no geometry is bound), and `AttackBridge.check` applies the same rule when it is
configured with `requiresLineOfFire`. A host that spawns projectiles directly through `ProjectileSimulationBridge`
still calls `LineOfFire` itself. Presentation never calls it and never applies damage.

## Presentation

`ProjectileSimulationBridge` exposes the simulation to GDScript (`spawn`, `step`, `set_targets`,
`set_damage_sink`, `get_states`, `drain_events`, and for blasts `set_area_damage` and `spawn_blast`).
`set_targets(ids, positions, layers)` takes 3D positions (`Vector3(x, height, z)`; 2D passes `(x, 0, y)`)
and `TargetLayers` ids (missing = ground). `spawn_typed(..., damage_type, target_layers)` and
`spawn_blast(..., blast, target_layers)` take the projectile's layer mask (-1 = every layer); `spawn` hits every
layer. Event outcomes are `"hit"`, `"timeout"`, `"target_lost"` and `"target_layer"`. The sink is `func(target, amount, source, damage_type: StringName) -> int`
and receives the damage type name given to `spawn_typed` (`ProjectileData.damage_type`; `spawn` and `&""` are untyped). `ProjectilePresenter`
(`features/combat/presentation/projectile_presenter.gd`) reads states through `ProjectileSnapshot`, binds one
visual per projectile with `PresentationBindings`, and re-emits `effect(outcome, position, event)`. The 2D
(`ProjectileAdapter2D`) and 3D (`ProjectileAdapter3D`) adapters are the only difference; both take an optional
visual scene (sprite or mesh) and none of them touches damage. Neither computes an arc: the 3D adapter places
the visual at the simulated position, and the 2D adapter lifts it up the screen by the simulated height
(`height_scale` pixels per unit). `ProjectileData` is the data resource;
`ProjectileData.spawn(..., source_team, target_layers)` spawns it (a blast when `blast_radius` > 0, through the
`AreaDamageBridge` given to `set_area_damage`), and `ProjectileAttackComponent.launch(...)` spawns from a unit
with the owner's team and its `target_layers`.

Demo: `demo/projectiles/projectile_2d.tscn`, `projectile_3d.tscn` (a ground target and an aircraft at
altitude). Tests: `tests/csharp/ProjectileSimulationTest.cs` (aircraft at altitude, a shot under it, an arcing
shell at impact, target layers, determinism), `tests/csharp/AreaDamageTest.cs` (blast heights),
`tests/gdscript/test_projectile_presentation.gd`.
