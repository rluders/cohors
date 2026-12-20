# Transactional upgrades (M10-07)

`RTSFramework.Upgrades` (`godot/addons/cohors/dotnet/Upgrades/`) applies a game-authored upgrade to a team as one
transaction. It stores and executes; it defines no tech tree, era, resource name or balance value.

## Responsibilities

| Concern | Owner |
|---|---|
| Is the condition met? (prerequisites, #218) | the caller, passed in as `UpgradePrerequisiteSnapshot` |
| Is it unlocked for the team? (#236) | the caller, same snapshot |
| Pay the cost | the caller's `IUpgradeEconomy` adapter (C-17); the framework never reads stock |
| Install effects | `UpgradeSystem`: M10-01 modifiers, team production policy, `IUpgradeCapabilityEffect` |

`UpgradeDefinition` is immutable data: `UpgradeId`, `Revision`, `SourceKey` (the modifiers' owner key), allowed
`UpgradeScope`s, `UpgradeRepeatPolicy` (+ `MaxApplications`, 0 = no cap), `ExclusiveGroup`, `Revocable`, cost lines
and effects. Owner scope is `TeamId` (an int wrapper, so a future PlayerId can be added without reinterpretation).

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

## Tests

`godot/tests/csharp/UpgradeSystemTest.cs`.
