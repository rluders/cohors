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
  `isValidTarget` adapter). A modifier with an `AppliesTo` kind lands only on targets whose kind (the `kindOf`
  constructor adapter) matches; "" is every target.
- `FutureProduction`: team-wide; the request must name no targets. Entries land in `UpgradeSystem.Production`
  (`ProductionUpgradePolicies`), which a C-18 host reads (`Total(team, key, producerKind)`) when it enqueues an item.

**In-progress production:** applying never edits a `ProductionQueue`. Items already queued or in progress keep the
values they were enqueued with; only items enqueued after the commit see the policy. Revoking removes the policy
the same way.

**Entities created later (#444):** `ApplyToNewEntity(team, entity, out added)` installs the modifiers of every
application the team holds on an entity that did not exist at the commit (a produced unit): once per application,
filtered by `AppliesTo`, whatever scope each application was requested with. It skips the applications the entity
already has (it was a target, or joined before), so calling it twice adds nothing. The modifiers belong to their
application, so a revoke removes them too. It is immediate (not staged), pays nothing and fires no event; capability
effects and production policies are team-wide and are not run again. All or nothing: an attribute error installs
nothing.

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

## GDScript: `UpgradeModule` (#444)

`UpgradeModule` (`addons/cohors/dotnet/Upgrades/UpgradeModule.cs`, a global class) is the GDScript face of
`UpgradeSystem`, wired to the other GDScript modules:

| Piece | Module |
|---|---|
| Modifiers land in | the `AttributeBridge` given to `configure` (modifier `attribute` keys are its keys) |
| Cost is paid from | the team stock of the `EconomyModule` given to `configure` (`create_team_stock`); cost keys are resource types |
| Requirements are checked by | the `RequirementModule` given to `use_requirements`, against the context the game last set with `set_requirement_context(team, context)` (a team without one fails closed) |

An upgrade is an `UpgradeData` resource or a Dictionary with the same keys: `id`, `cost` (`{type: amount}`),
`modifiers` (`{attribute, op, value, priority, applies_to}`), `repeat` (`one_time` or `repeatable`),
`max_applications`, `exclusive_group`, `requirement`, `revocable`. Unknown keys are refused, so a typo is an error.
The module allows both scopes; the modifiers' owner key is a stable hash of the id.

The game tells the module which entities each team has (`add_entity(entity, team, kind)`, `remove_entity`). An
apply targets the team's entities at the step; `add_entity` is the one call that gives a new entity everything its
team owns (`ApplyToNewEntity`). A team with no entities can still research: the application is recorded and its
modifiers reach the first entity added.

`submit(team, id)` / `submit_revoke(team, id)` stage; `step(tick)` on the game's tick commits in order and returns one
Dictionary per request (`team`, `upgrade`, `status`, `applications`, `detail`). Then the signals follow, in the same
order: `upgrade_applied(team, upgrade, applications)`, `upgrade_refused(team, upgrade, status)` (the status in
snake_case: `already_applied`, `unaffordable`, `prerequisite_failed`...) and `upgrade_revoked(team, upgrade)`.
Queries: `is_owned`, `application_count`, `owned_by(team)` (definition order). `configure`, `use_requirements` and
`define` are refused after the first step: the definitions are fixed once the game runs.

The requirement context is pushed, not pulled: a GDScript lambda does not survive being stored on the C# side (see
`AbilityLibraryBridge`), so the module keeps a parsed snapshot per team instead of a callback.

**Research in the production queue.** `ProductionComponent.request_item(key, duration, cost, population)` queues an
item that is not a scene ([production.md](production.md)); `item_completed(key)` reports it. Submit it there. There
are two ways to pay for it:

- **Pay on apply** (the upgrade has a `cost`, the example below): the upgrade pays when its step applies it. A
  cancelled research has paid nothing, and two requests for a one-time upgrade in the same step (two buildings
  finishing together) pay once and refuse the second (`already_applied`). **The risk:** the stock is only checked at
  the end, so gold spent while the research runs makes it fail with `unaffordable` after its time is spent; the
  queue is empty and nothing is owned.
- **Pay on queue** (what most strategy games do): define the upgrade without `cost`, charge the stock before
  `request_item()`, give it back on `item_cancelled`, and give it back on `upgrade_refused` (expect
  `already_applied` when two buildings finish the same upgrade). The research can then never fail for money at the
  end. A sketch follows the first example.

```gdscript
var attributes := AttributeBridge.new()
attributes.configure([{"id": 0, "key": "armor", "default": 0.0, "min": 0.0, "max": 100.0}])
var economy := EconomyModule.new()
economy.create_team_stock(TEAM, -1)
economy.deposit(economy.stock_of_team(TEAM), "gold", 100)
var upgrades := UpgradeModule.new()
upgrades.configure(attributes, economy)
upgrades.define({"id": "plate_armor", "cost": {"gold": 30},
	"modifiers": [{"attribute": "armor", "op": 0, "value": 2.0, "applies_to": "footman"}]})

# The barracks researches it in its queue; the module applies it on the game's tick.
barracks.item_completed.connect(func(key: StringName) -> void: upgrades.submit(TEAM, String(key)))
barracks.request_item(&"plate_armor", 1.5)
upgrades.upgrade_refused.connect(func(_team: int, id: String, status: String) -> void: print(id, " refused: ", status))

func _on_tick(tick: int) -> void:
	upgrades.step(tick)

# A footman produced later gets what the team researched, in one call.
func _on_unit_spawned(id: int) -> void:
	attributes.set_base_batch(PackedInt64Array([id]), attributes.get_attribute_id("armor"), PackedFloat32Array([0.0]))
	upgrades.add_entity(id, TEAM, "footman")
```

The base-builder demo (`godot/demo/base_builder/`, key **R**) researches `plate_armor` this way.

Pay on queue, with the same modules (`test_upgrade_module.gd` runs this pattern):

```gdscript
# Pay on queue: the upgrade has no "cost"; the game charges the stock and gives it back.
const RESEARCH_COSTS := {&"plate_armor": {"gold": 30}}

upgrades.define({"id": "plate_armor",
	"modifiers": [{"attribute": "armor", "op": 0, "value": 2.0, "applies_to": "footman"}]})
barracks.item_completed.connect(func(key: StringName) -> void: upgrades.submit(TEAM, String(key)))
barracks.item_cancelled.connect(func(key: StringName, _refund: int) -> void: _pay_back(key))
# Two buildings finishing the same upgrade: the second is refused (already_applied) and paid back.
upgrades.upgrade_refused.connect(func(_team: int, id: String, _status: String) -> void: _pay_back(StringName(id)))

func research(barracks: ProductionComponent, key: StringName) -> bool:
	var stock := economy.stock_of_team(TEAM)
	var cost: Dictionary = RESEARCH_COSTS[key]
	if barracks.is_full() or upgrades.is_owned(TEAM, String(key)):
		return false
	for type: String in cost:
		if economy.stock_amount(stock, type) < cost[type]:
			return false
	for type: String in cost:
		economy.withdraw(stock, type, cost[type])
	if not barracks.request_item(key, 1.5):
		_pay_back(key)
		return false
	return true

func _pay_back(key: StringName) -> void:
	var cost: Dictionary = RESEARCH_COSTS[key]
	for type: String in cost:
		economy.deposit(economy.stock_of_team(TEAM), type, cost[type])
```

## Tests

`godot/tests/csharp/UpgradeSystemTest.cs` (the transaction, `AppliesTo`, `ApplyToNewEntity`),
`godot/tests/gdscript/test_upgrade_module.gd` (the module through a building's queue: paid, on a living and a later
unit, cancelled in the queue, asked twice in one step) and `test_genre_demos.gd` (the base-builder research).
