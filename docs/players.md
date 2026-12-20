# Player and team modifiers, strategic capabilities (M10-04)

Specializations, doctrines and commanders change the rules of a *player*, not of a unit. The framework keeps
that state in `PlayerContext` (`addons/cohors/dotnet/Players/`), keyed by a stable `PlayerId`, with no scene
node and no entity. It defines no factions, generals, trees or balance values.

## Identity (audit)

- Entities carry a `ushort` team (`EntityStorage.Team`); there was no player identity. `PlayerId` (a `uint` the
  game assigns, `None` = `uint.MaxValue`) is new and **distinct from entity ownership**: it says who holds the
  strategic state, not who owns a unit. The player's team is the same `ushort`, so the context agrees with team
  checks in combat, vision and abilities.
- M9-03 (generic ownership/capture, #226) is not merged. This change does not touch ownership transfer; when
  it lands, an owner change of an *entity* leaves player grants alone, since they belong to the player.

## Scopes and evaluation

- **Player scope**: grants held by one player. **Team scope**: grants held for every active player of a team.
- Modifiers use M10-01, not a second pipeline: the context owns one `AttributeSet` whose targets are synthetic
  scope IDs (`EntityId(player, 1)`, `EntityId(team, 2)`). Order is base, add, multiply, override, clamp.
- Queries (`TryEvaluate`, `TryEvaluateTeam`, `EvaluateBatch`) are pure, read at query time and never
  materialized into entities. A scope with no grants returns the definition default.
- The context never merges scopes. A consumer (production, economy, movement, combat) reads the player value,
  the team value and its entity value and combines them in its own adapter, so precedence is explicit per system.
  `EvaluateBatch` returns the revision all values were read at.

## Grants and capabilities

A `PlayerGrant` is a bundle: modifiers plus capability IDs, added under a caller-chosen `uint` key and removed
together by `StageRevoke`/`StageTeamRevoke`. A capability is an opaque string, normally an M10-02 ability ID.
`HasCapability` is true if the player's own grants or its team's grants hold it; holding it through several
grants lasts until the last is revoked. `Capabilities(player)` is sorted, so it is deterministic.

Activation: `StageActivate(player, capability, payload)`. At the boundary the context checks the player is
active and holds the capability, then calls the injected `IStrategicExecutor` once. The executor is the adapter
to the ability runtime (cost, target, cooldown, effect); cooldowns and charges stay there. With no executor the
result is `NoExecutor`; a refusal is `ExecutorRefused` with the executor's reason.

## Tick boundary and revisions

`Commit(tick)` does, in order: expire modifiers whose `ExpiresAtTick` has come; apply staged changes in staging
order, each producing one `PlayerCommandResult` (a refused change changes nothing); sweep team scopes with no
active player. `Revision` moves once per commit that changed state. `TryGetPlayerRevision(player)` moves only
when something affecting that player changed (own grants, its team's grants, its team, its status), so a
consumer caches derived state against it. Reads between commits see the last commit.
Capability expiry is not modelled: only modifiers carry `ExpiresAtTick`; revoke a grant to end a capability.

## Lifecycle

| Event | Result |
|---|---|
| Team change | Own grants stay with the player; it stops seeing the old team scope and sees the new one. |
| Elimination | All grants, modifiers and capabilities removed; the record stays (`Eliminated`); later grants, team changes and activations are refused (`PlayerEliminated`); queries return false. |
| Leave | Same removal, and the record is deleted; the ID can join again and inherits nothing. |
| Last active player leaves a team | The team scope and its grants are dropped at that boundary. |
| Losing a specialization | `StageRevoke` of its key removes its modifiers and capabilities atomically. |

`ModifierCount` and `TeamScopeCount` expose the live state so tests can prove nothing is orphaned.

## Example

```csharp
var context = new PlayerContext(registry, executor);         // executor adapts the ability runtime
context.StageJoin(new PlayerId(1), team: 1);
context.Commit(tick);                                         // joined
context.StageGrant(new PlayerId(1), key: 100, new PlayerGrant(
	modifiers: new[] { new PlayerModifier(buildSpeed, ModifierOp.Multiply, 1.25f) },   // passive
	capabilities: new[] { "strategic.airstrike" }));                                   // unlock
context.StageActivate(new PlayerId(1), "strategic.airstrike", payload: targetCell);   // active
var results = context.Commit(tick + 1);                       // grant applied, then activation executed
context.TryEvaluate(new PlayerId(1), buildSpeed, out var multiplier);   // 1.25 for this player only
```

The sample is exercised by `godot/tests/csharp/PlayerContextTest.cs`; there is no demo scene, because the
feature has no presentation and the issue excludes player UI.
