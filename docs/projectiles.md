# Projectiles (C-16, M6-03)

Hit resolution is simulation logic. The visible projectile is presentation: it follows simulation
state by ID and never applies damage.

## Simulation

`ProjectileSimulation` (`addons/cohors/dotnet/Combat/ProjectileSimulation.cs`) is pure managed code with
no Godot types and no Node references. A projectile is data, `ProjectileSpec`:

| Field | Meaning |
|---|---|
| `Motion` | `Instant` resolves on its first step; `Travelling` homes on the target at `Speed`; `Arcing` travels the same way with a parabolic height of `ArcHeight` |
| `Speed`, `HitRadius`, `Lifetime`, `Damage` | ground-plane units per second, hit distance, seconds before timeout (0 = never), amount sent to the damage model |

There is one class for all three kinds. Rules, applied each `Step(dt)` in spawn order:

1. If the target is no longer in the `IProjectileTargetView`, the projectile ends as `TargetLost`. No damage.
2. If the ground-plane distance to the target is at most `HitRadius + step`, the projectile snaps onto the
   target and ends as `Hit`, handing `Damage` to the `IProjectileDamageSink`. A fast projectile cannot tunnel.
3. Otherwise it moves; if its age reached `Lifetime` it ends as `Timeout`. No damage.

Hits use the ground plane (`X`, `Z`) only. Height (`Y`) is presentation, so a 2D and a 3D world resolve
identically. Spawning never applies damage; only a hit does, and only through the sink.

Targets are read through `IProjectileTargetView` by `EntityId` (a snapshot or a table, never a Node), so any
number of projectiles share one target reference and all see it move or die. The view is only as fresh as the host makes it: a target killed during a `Step`
stays visible to later projectiles in that step, and they report `Hit` if they are within hit distance of its last known position, until the host updates the snapshot
or table (for example from the damage sink). Damage leaves through
`IProjectileDamageSink.Apply(target, amount, source)`, which the host wires to the damage model (M6-01
`DamageSystem.Apply`, or a Node entity's `DamageableComponent`).

Each end of flight appends a `ProjectileEvent` (outcome, projectile, source, target, position, applied) that
presentation uses for effects. `States` lists live projectiles with this and the previous tick position.
Deterministic: no clocks, no randomness. Projectile IDs come from their own allocator, so bind them only in
projectile bindings, not next to unit IDs.

## Line of fire

Projectile hit resolution does not consult obstruction. A direct-fire weapon is validated before launch by
the line-of-fire query (see [combat.md](combat.md#direct-fire-line-of-fire-m8-08)); that clear answer is a
launch-time check, not an impact rule. `AttackSystem` runs it for attacks; `ProjectileAttackComponent.launch`
and `AttackBridge.Check` do not, so the host must call `LineOfFire` and reject non-clear results before it
spawns a direct-fire projectile. Presentation never calls it and never applies damage.

## Presentation

`ProjectileSimulationBridge` exposes the simulation to GDScript (`Spawn`, `Step`, `SetTargets`,
`SetDamageSink`, `GetStates`, `DrainEvents`). `ProjectilePresenter`
(`features/combat/presentation/projectile_presenter.gd`) reads states through `ProjectileSnapshot`, binds one
visual per projectile with `PresentationBindings`, and re-emits `effect(outcome, position, event)`. The 2D
(`ProjectileAdapter2D`) and 3D (`ProjectileAdapter3D`) adapters are the only difference; both take an optional
visual scene (sprite or mesh) and none of them touches damage. `ProjectileData` is the data resource;
`ProjectileData.spawn(...)` spawns it, and `ProjectileAttackComponent.launch(...)` spawns from a unit.

Demo: `demo/combat/projectile_2d.tscn`, `projectile_3d.tscn`. Tests: `tests/csharp/ProjectileSimulationTest.cs`,
`tests/gdscript/test_projectile_presentation.gd`.
