# Requirements and prerequisites (M8-05)

A requirement is immutable data that answers "may this happen?" for production, placement, abilities or
unlocks. The framework evaluates it; **the game owns what the facts mean**. There is no tech tree, no resource
spending and no unlock progression here: evaluation reads a context and writes nothing.

## Pieces (`addons/cohors/dotnet/Requirements/`)

| Piece | Role |
|---|---|
| `RequirementAll` / `RequirementAny` / `RequirementNot` / `RequirementPredicate` | The definition tree. Empty `All` passes, empty `Any` fails. |
| `RequirementContext` | Read-only facts for one batch: `Revision` stamp, flags, named integers, unlocked ids, optional services. Copied from what the host passes. |
| `RequirementRegistry` | Predicate evaluators by type id. Built-ins: `flag_set`, `integer_at_least`, `unlocked`. `Register` returns false on a duplicate id. |
| `IRequirementEvaluator` | The game's custom predicate. Must be pure. |
| `RequirementEvaluator` | Evaluates a tree or a batch against one context. Copies the registry at construction. |
| `RequirementCatalog` / `IRequirementGate` | Named definitions. Production, placement and abilities depend on `IRequirementGate.Check(id, context)` only. |
| `RequirementModule` | GDScript face: `define(id, dict)`, `check(id, context)`, `explain(id, context)`. |

## Results

`RequirementResult` has a `Status` (`Passed`, `Failed`, `InvalidDefinition`, `MissingContext`,
`UnsupportedPredicate`), the context `Revision`, and ordered `Failures` of `(Path, Code, Status, Key)`. Codes are
stable identifiers (`flag_not_set`, `value_below_threshold`, `not_unlocked`, `not_satisfied`, `any_empty`,
`predicate_unsupported`, `value_missing`, ...), never localized text; paths are child indexes (`/1/0`).

- A missing context, a missing definition or an unknown requirement id is reported, never a silent pass.
- `Not` inverts only `Failed`; invalid, unsupported or missing-context children propagate unchanged.
- `All` and `Any` short-circuit in child order; `diagnostic` evaluates every child to list all reasons.
  When children disagree the worst status wins (invalid, unsupported, missing, failed).
- `Any` is plain boolean OR: a passing child clears the failures collected from earlier siblings, so a passing
  sibling wins over an unsupported or missing-context predicate.
- A custom evaluator that throws is reported as `InvalidDefinition` with code `predicate_threw:<ExceptionType>`
  at that node; it never propagates out of `Evaluate`.
- Depth is limited to 32 and node count to 1024; larger trees are `InvalidDefinition`.

Services attached with `RequirementContext(services: ...)` are visible to every custom evaluator: attach only
immutable snapshots, never live systems (economy, queues, the simulation), or evaluation stops being pure.

Cost: [performance/requirements/report.md](performance/requirements/report.md).

## Ownership, resources and placement

Ownership, building presence and resource thresholds are not hard-coded. The host publishes them as integers
or flags (for example `wood` = stock amount, `count:barracks` = presence, `owner` = player id) and definitions
use `integer_at_least` / `flag_set`. Evaluation never withdraws a cost: the economy and the production policy
still decide that, after the gate passes. `ProductionQueue` and `ResourceStock` are untouched by a check.

## Example

```csharp
var registry = RequirementRegistry.CreateDefault();
registry.Register(new MyOwnerEvaluator());              // game predicate, no framework change
var catalog = new RequirementCatalog(new RequirementEvaluator(registry));
catalog.Define("barracks_unit", new RequirementAll(new RequirementNode[] {
    new RequirementPredicate(RequirementTypes.Unlocked, "barracks"),
    new RequirementPredicate(RequirementTypes.IntegerAtLeast, "wood", 50),
}));
var context = new RequirementContext(tick, values: new Dictionary<string, long> { ["wood"] = stock.Amount("wood") },
    unlocked: unlockedIds);
IRequirementGate gate = catalog;
if (gate.Check("barracks_unit", context).Passed) { queue.Enqueue(item); }
```

```gdscript
var req := load("res://addons/cohors/dotnet/Requirements/RequirementModule.cs").new()
req.define("barracks_unit", {"type": "all", "children": [
	{"type": "unlocked", "key": "barracks"},
	{"type": "integer_at_least", "key": "wood", "value": 50}]})
var result: Dictionary = req.explain("barracks_unit", {"revision": 7, "values": {"wood": 20}, "unlocked": []})
# result["passed"] == false; result["failures"] lists path/code/key for each reason
```

Custom predicates are registered from C# (`RequirementModule.Registry`) before the first `define`.

Tests: `tests/csharp/RequirementEvaluatorTest.cs`, `tests/gdscript/test_requirement_module.gd`.
