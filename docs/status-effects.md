# Status effects and timed modifiers (M10-03)

Reusable lifecycle for temporary and persistent effects (buffs, debuffs, damage over time, stun, auras).
The framework owns *when* an effect starts, ticks, refreshes and ends; the game owns *what* it means
(handler callbacks, opaque `Payload`, and the modifiers it contributes). No damage formulas, crowd-control
balance, visuals or game-specific immunities live here.

## Pieces

| Piece | Where | Role |
|---|---|---|
| `EffectDefinition` | `addons/cohors/dotnet/Gameplay/StatusEffects.cs` | Immutable: stable `EffectDefinitionId`, `StackingPolicy`, tick durations, dispel/transfer/source-destroyed policy, modifiers. `Validate()` returns an error string or null. |
| `StatusEffectSystem` | same | Storage, deterministic `Tick`, `Apply`/`ApplyBatch`, `Remove`/`RemoveBatch`, `Dispel`, `Transfer`, `OnEntitiesDestroyed`, snapshots, lifecycle events. Plain C#, tick-owned, no Node, SceneTree, wall clock or global RNG. |
| `IEffectHandler` | same | The game's meaning: `OnStart`, `OnPeriodic`, `OnEnd` with injected `EffectCapabilities`. Callbacks run after system state is committed; follow-up work goes through `EffectContext.RequestApply/RequestRemove`. |
| `IEffectModifierSink` | same | The injected modifier capability. |
| `AttributeSetEffectSink` | `.../AttributeSetEffectSink.cs` | The M10-01 adapter: modifiers go into an `AttributeSet`, tracked per instance. |

## Semantics

- **Ticks only.** Applied at tick T with duration D, an effect is active through T + D - 1 and gone from T + D
  (`DurationTicks` 0 = persistent). Periodic callbacks fire at T + k * period, including the expiry tick,
  before expiry is processed.
- **Stacking is mandatory data**, never a default: `Independent`, `RefreshDuration`, `Replace`, `BoundedStack`
  (`MaxStacks`, each application refreshes the duration), and `Reject`.
- **Ordering** on one tick: periodic callbacks, then expirations, each in ascending instance ID; batches apply
  and remove in request order / ID order. Instance IDs are assigned monotonically.
- **Exactly-once end.** Every instance ends in one place: storage and modifiers are cleaned first, then the single
  `Ended` event and `OnEnd` run. A second `Remove` is a no-op. Reasons: `Expired`, `Removed`, `Dispelled`,
  `TargetDestroyed`, `SourceDestroyed`, `Replaced`.
- **Events** are lifecycle transitions only (`Started`, `Refreshed`, `Ended`); `Periodic` events exist only when a
  definition sets `EmitPeriodicEvents`. Snapshots (`EffectSnapshot`) are immutable.
- **Policies beyond the original list**, all explicit and tested: `Reject` stacking, `IEffectImmunityPolicy`
  (the host decides immunity), `Dispellable`/`Tags` with `Dispel(target, tagMask)`, `Transferable` with
  `Transfer`, and `SourceDestroyedPolicy` (`Keep` or `Remove`).

## Modifiers through M10-01

`AttributeSetEffectSink` is the single path into `AttributeSet`:

- `EffectModifier.Attribute` is an `AttributeId` value, `Op` a `ModifierOp` value.
- `Set` replaces the instance's modifiers with `AddModifiers` (one revision), expiring at the effect's expiry tick.
  N stacks add N copies of each modifier, so Add sums and Multiply compounds.
- `Remove` is keyed by instance and idempotent (`RemoveModifiers`), so expiry, dispel, replace, transfer and target
  despawn leave no orphan, even if the host already dropped the entity with `AttributeSet.RemoveEntity`.
- `Validate(definition)` checks attributes and ops against the registry when registering. A rejected `Set` throws
  `InvalidOperationException` rather than hiding the error.
- An invalid source entity falls back to an owner-key source so environmental effects still work.

```csharp
var sink = new AttributeSetEffectSink(attributes);
var effects = new StatusEffectSystem(sink, world.IsAlive);
effects.Register(slow); // slow.Stacking = StackingPolicy.RefreshDuration, DurationTicks = 60
effects.Apply(new EffectApplication(slow.Id, source, target));
effects.Tick(world.Tick);
```

## GDScript bridge (#389)

`StatusEffectBridge` (`addons/cohors/dotnet/Gameplay/StatusEffectBridge.cs`) is the GDScript handle on one
`StatusEffectSystem`, in the style of `AbilityRuntimeBridge`:

- `configure(attribute_bridge)` builds the system over an `AttributeSetEffectSink` on that bridge's set. If the
  attribute bridge is configured again, mutating calls are refused until this bridge is configured again too.
- Definitions are `StatusEffectData` resources: `Id` (a name), `DurationTicks`, `PeriodTicks`, `Stacking` (a name;
  empty is refused, as `EffectDefinition` has no default), `MaxStacks`, `Tags` (names, mapped to the 64 tag bits
  per bridge in first-use order), `Dispellable`, `RemoveWhenSourceDestroyed`, and `Modifiers` by attribute key.
  `register_effect` checks them (keys against the registry, ops, finite values, then `Validate()`) and returns ""
  or a readable reason. Periodic events are always on for a definition with a period.
- Liveness: an entity is alive until `entities_destroyed` names it (the bridge keeps the destroyed IDs, which are
  generational). An invalid source (`EntityId.INVALID`) is an environmental effect.
- `tick(t)` advances one tick at a time and emits after each, so signal handlers see the tick they belong to.
- Signals (`effect_started`, `effect_refreshed`, `effect_periodic`, `effect_ended` with the reason name) are emitted
  from the drained events after the call has committed. While they are emitted, `apply`, `remove`, `dispel` and
  `entities_destroyed` are queued and run afterwards in request order (then their own signals), the
  `EffectContext` rule of the C# handlers; `tick` and `configure` are refused there. A chain that keeps queuing for
  1024 rounds is reported with `push_error` and dropped.
- Transfer, immunity policies and C# handlers are not exposed; a game that needs them uses the C# system.

Tests: `godot/tests/gdscript/test_status_effect_bridge.gd`. The abilities tutorial's Sprint and the team modifiers
demo's recon rush use it.

Tests: `godot/tests/csharp/StatusEffectSystemTest.cs` (lifecycle, stacking, ordering, determinism) and
`godot/tests/csharp/AttributeSetEffectSinkTest.cs` (real `AttributeSet`: no orphans, revisions move).
