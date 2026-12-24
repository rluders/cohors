# Transactional upgrades (M10-07)

`Cohors.Upgrades` (`godot/addons/cohors/dotnet/Upgrades/`) applies a game-authored upgrade to a team as one
transaction. It stores and executes; it defines no tech tree, era, resource name or balance value.

## Responsibilities

| Concern | Owner |
|---|---|
| Is the condition met? (prerequisites, #218) | `UpgradeDefinition.RequirementId`, checked by the `IRequirementGate` (e.g. `RequirementCatalog`) with the team's `RequirementContext` from the `requirementContext` provider; missing context or unknown id fails (`PrerequisiteFailed`) |
| Is it unlocked for the team? (#236) | `UpgradeDefinition.Unlock`, checked against the real `UnlockState` for the request's team (`Locked`) |
| Pay the cost | `IUpgradeEconomy`; `ResourceStockUpgradeEconomy` is the adapter over C-17 `ResourceStock` (one stock per team, cost line resource = stock type); the framework never reads stock |
| Install effects | `UpgradeSystem`: M10-01 modifiers, team production policy, `IUpgradeCapabilityEffect` |

`UpgradeDefinition` is immutable data: `UpgradeId`, `Revision`, `SourceKey` (the modifiers' owner key), allowed
`UpgradeScope`s, `UpgradeRepeatPolicy` (+ `MaxApplications`, 0 = no cap), `ExclusiveGroup`, `Revocable`, cost lines
and effects. Owner scope is `Cohors.Unlocks.TeamId` (shared with the #236 unlock state; an int wrapper, so a future PlayerId can be added without reinterpretation).

## Transaction

`Submit` stages a request; `Step(tick)` commits them in order at the tick boundary, each independently.
Checks run in this order and the first failure returns its status without touching anything:
`UnknownUpgrade`, `StaleRevision`, `AlreadyApplied` / `CapReached`, `ExclusiveGroupConflict`, `Locked`,
`PrerequisiteFailed`, `UnsupportedScope`, `InvalidTarget`, `Unaffordable`.

Then: reserve cost -> install effects -> commit cost -> record. If an effect refuses or throws, everything installed
is removed (newest first) and the reservation is released (`EffectFailed`, reason in `Detail`). If the economy
refuses the commit, effects are removed and the hold released (`CommitFailed`). Events (`UpgradeEvent`) are delivered
after the step, once per committed apply/revoke.

## Scopes

- `ExistingEntities`: modifiers are added to the entities named in the request (valid, unique, accepted by the
  `isValidTarget` adapter). Entities created later are not affected.
- `FutureProduction`: team-wide; the request must name no targets. Entries land in `UpgradeSystem.Production`
  (`ProductionUpgradePolicies`), which a C-18 host reads (`Total(team, key, producerKind)`) when it enqueues an item.

**In-progress production:** applying never edits a `ProductionQueue`. Items already queued or in progress keep the
values they were enqueued with; only items enqueued after the commit see the policy. Revoking removes the policy
the same way.

## Revoke

Explicit per upgrade (`Revocable`). A revoke removes every application's effects for the team and resets the count;
it never refunds the cost. A non-revocable or never-applied upgrade returns `NotRevocable` / `NotApplied`.

## Eligibility sources

`UpgradeSystem` reads eligibility itself at the tick boundary: pass `unlocks`, `requirements` and `requirementContext`
to the constructor. A definition naming an unlock or requirement without its source is rejected at construction.
There is no caller-supplied snapshot, so a request cannot assert eligibility.

## Economy adapter

`ResourceStockUpgradeEconomy` reserves by withdrawing the whole cost from the team's `ResourceStock` (all or
nothing), commits by forgetting the hold, and releases by depositing it back. A failed effect therefore leaves the
real stock unchanged. If a capacity-limited stock filled up in between, the overflow is counted in `LostOnRelease`.

## Tests

`godot/tests/csharp/UpgradeSystemTest.cs`.
