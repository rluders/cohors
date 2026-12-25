# Team modifiers and strategic capabilities (M10-04)

Specializations, doctrines and commanders change the rules of a *team*, not of a unit. The framework keeps that
state in `TeamContext` (`addons/cohors/dotnet/Teams/`), keyed by `TeamId` (the owner scope of M9-03/M10-06), with
no scene node and no entity. It defines no factions, generals, trees or balance values.

## Identity

- Scope is `TeamId`, as decided on #230/#226. There is **no `PlayerId` and no player or team registry**: a host
  that has several players on one team maps them to the team and stages the team's changes itself. Joining,
  leaving and a player switching teams are host concerns; the framework only sees the team.
- A team needs no registration. Its state appears with its first grant and is just that team's grants plus a
  revision counter and an elimination flag. Negative teams (the neutral/unowned side) are refused (`InvalidTeam`).
- M9-03 ownership transfer of an *entity* leaves team grants alone, since they belong to the team.

## Scope and evaluation

- Modifiers use M10-01, not a second pipeline: the context owns one `AttributeSet` whose targets are synthetic
  team scope IDs. Order is base, add, multiply, override, clamp.
- `TryEvaluate(team, attribute)` and `EvaluateBatch` read the team's own value (definition default modified by its
  grants); they are pure, read at query time, and never copied into entities.
- **Entity adapter**: `TryEvaluateEntity(entitySet, entity, team, attribute)` reads the entity's value (base and
  own modifiers) from the entity `AttributeSet`, then applies the team's modifiers on top with the same pipeline
  (`AttributeSet.EvaluateOver`). Precedence: entity modifiers, then team add, then team multiply; a team override
  replaces the result; the attribute clamp applies once, last (the entity's own value is not clamped before the team's modifiers). The team is an argument, so an entity that changes team
  is read under the new team on the next call. A negative or eliminated team contributes nothing.

## Grants and capabilities

A `TeamGrant` is a bundle: modifiers plus capability IDs, added under a caller-chosen `uint` key and removed
together by `StageRevoke`. A capability is an opaque string, normally an M10-02 ability ID; holding it through
several grants lasts until the last is revoked. `Capabilities(team)` is sorted, so it is deterministic.

Activation: `StageActivate(team, capability, payload)`. At the boundary the context checks the team is not
eliminated and holds the capability, then calls the injected `IStrategicExecutor` once. `AbilityStrategicExecutor`
is the adapter over the M10-02 `AbilityRuntime`: the capability ID is the ability ID, each team gets a synthetic
runtime owner (`DefaultOwner`, never an entity), and the activation is a staged runtime request, so cost,
cooldown, charges, target rules and the result are the runtime's. `TryExecute` returns true when the request was
staged; call `team.Commit(tick)` then `runtime.Tick(tick)` each simulation tick and read refusals (`OnCooldown`,
`CostRejected`...) from `runtime.Results`. A slot is created on first use and kept, so revoke and re-grant does
not reset a cooldown; elimination and remap call `TeamReleased`, which cancels the team's requests still staged in the runtime and
removes its runtime slots (a remap therefore resets the source team's cooldowns; the target keeps any slot it
already had, cooldown included, and capabilities without an existing target slot start fresh). The adapter refuses an ability
ID the runtime does not know and a passive ability, whose grant would apply its effect with nothing to revoke it
(`ExecutorRefused`). An exception from `TeamReleased` is contained: the change stands and the command's `Detail`
reports `release failed`. With no executor the result is `NoExecutor`; a refusal, or an
exception from the executor, is `ExecutorRefused` with the reason.

## Tick boundary and revisions

`Commit(tick)` does, in order: expire modifiers whose `ExpiresAtTick` has come; apply staged changes in staging
order, each producing one `TeamCommandResult` (a refused change changes nothing). The staging list is always
consumed, even when the executor throws, so the next commit never replays entries. `Revision` moves once per
commit that changed state (a remap of a team without grants changes nothing). `TryGetTeamRevision(team)` moves only when something affecting that team changed.
Reads between commits see the last commit. Only modifiers carry `ExpiresAtTick`; revoke a grant to end a capability.

## Lifecycle

| Event | Result |
|---|---|
| Revoke (losing a specialization) | `StageRevoke` of its key removes its modifiers and capabilities atomically. |
| Remap | `StageRemap(from, to)` moves every grant (live modifiers with their expiry, capabilities) to `to`, in key order; a modifier that expired in the same commit is not moved. Refused whole with `RemapConflict` if `to` holds one of the keys; `from` is left empty. |
| Elimination | `StageEliminate(team)`: all grants, modifiers and capabilities removed; later grants, revokes, remaps and activations are refused (`TeamEliminated`); queries return false. The flag is permanent. |

`ModifierCount` and `TeamsWithGrants` expose the live state so tests can prove nothing is orphaned.

## Example

```csharp
var context = new TeamContext(registry, executor);            // executor adapts the ability runtime
var team = new TeamId(1);
context.StageGrant(team, key: 100, new TeamGrant(
	modifiers: new[] { new TeamModifier(buildSpeed, ModifierOp.Multiply, 1.25f) },   // passive
	capabilities: new[] { "strategic.airstrike" }));                                  // unlock
context.StageActivate(team, "strategic.airstrike", payload: targetCell);             // active
var results = context.Commit(tick);                           // grant applied, then activation staged in the runtime
runtime.Tick(tick);                                           // the runtime resolves it: cost, cooldown, result
context.TryEvaluateEntity(unitAttributes, unit, team, buildSpeed, out var value);   // entity value x 1.25
```

Exercised by `godot/tests/csharp/TeamContextTest.cs`. `AbilityStrategicExecutor.TryGetSlot(team, capability, ...)`
returns the runtime owner and slot of a team's capability (false before its first activation and after a
release), so a host can read the cooldown or charges from the runtime.

## GDScript

`TeamContextBridge` (`addons/cohors/dotnet/Teams/TeamContextBridge.cs`) is the GDScript handle. It owns no
second registry or runtime: `configure(attribute_bridge, ability_runtime_bridge)` builds the context over the
registry the `AttributeBridge` holds and, when the ability bridge is not null, an `AbilityStrategicExecutor` over
that bridge's runtime, so the handler, cost, cooldown and results are the ability bridge's.

- Teams cross as `int`, entities as the packed 64-bit `EntityId`. Queries take packed arrays and return one float
  per item. `evaluate_teams` is NaN where `TryEvaluate` refuses (a negative or eliminated team, an unknown
  attribute); it keeps reading the context's own registry after the attribute bridge is reconfigured.
  `evaluate_entities` (the adapter) is NaN for an unknown entity or attribute, for mismatched lengths, and after
  the attribute bridge was reconfigured (its registry is no longer the context's); an eliminated or negative team
  gives the entity's own value.
- Calling `configure` again releases the previous context's slots and staged requests in the ability runtime, so
  their cooldowns reset; a failed `configure` changes nothing.
- `stage_grant(team, key, modifiers, capabilities)`: modifiers are Dictionaries (`attribute`, `op` 0 add / 1
  multiply / 2 override, `value`, optional `priority`, `expires_at_tick`). A key outside `uint` returns false and
  stages nothing; every other refusal is a `commit` result.
- `stage_activate(team, capability, target_kind, target_entity, x, y)`: the target is held by the bridge for the
  next `commit` and passed through the activation payload handle. The synthetic owner has no position or team
  in the runtime's target table, so strategic abilities use target kind none, a ground point with range 0, or an
  entity with rule any and range 0. A handler sees `get_team_owner(team)` as its `owner`.
- `commit(tick)` returns `{tick, kind, team, error, detail}` per staged change (`error` is "" or the `TeamError`
  name); call it before the ability bridge's `tick(tick)` and read activation outcomes from `drain_results()`.
- `get_cooldown_remaining(team, capability)` is -1 until the team's first activation of it.

Covered by `godot/tests/gdscript/test_team_context_bridge.gd`.

## Demo

`demo/teams/` (launcher entry "Team modifiers", 2D and 3D) gives two teams a doctrine each, with no commander
entity: red build speed x1.5 plus a ground-point barrage, blue +0.25 plus a recon sweep, both activated through
`AbilityRuntimeBridge`. The recon sweep also applies a timed buff to every blue unit, the `recon.rush` status
effect (build speed +0.5 for 90 ticks) through `StatusEffectBridge` (#389), whose modifier sits in the same
`AttributeBridge` under the team's. Revoking the red doctrine and eliminating blue remove every team effect at
the next tick.
`godot/tests/gdscript/test_team_modifiers_demo.gd` drives it in both dimensions. The doctrines are the demo's own.
