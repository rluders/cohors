# meta-name: Cohors ability effect handler
# meta-description: An ability definition and the handler AbilityRuntimeBridge calls when it is used.
# meta-default: false
extends RefCounted
## One ability: register() adds it to an AbilityRuntimeBridge, which checks target, range, cooldown
## and cost, then calls execute(). Grant it to a unit with `runtime.grant(entity_id, ID)`.

const ID := "my_ability"
## AbilityRuntimeBridge target kinds and rules (see the abilities tutorial).
const TARGET_ENTITY := 2
const RULE_HOSTILE := 0

var cooldown_ticks := 300
var max_range := 8.0


## Registers the ability with `runtime` (an AbilityRuntimeBridge). Returns false when it is refused.
func register(runtime: Object) -> bool:
	return runtime.register_ability({"id": ID, "target_kind": TARGET_ENTITY, "target_rule": RULE_HOSTILE,
		"range": max_range, "cooldown_ticks": cooldown_ticks}, execute)


## Runs once per accepted activation. Return {"ok": false, "reason": ...} to release the cost and
## start no cooldown. `caster` and `target` are packed EntityIds.
func execute(_caster: int, _kind: int, target: int, _x: float, _y: float, _at_tick: int, _payload: Variant) -> Dictionary:
	if target == EntityId.INVALID:
		return {"ok": false, "reason": "target_missing"}
	# Apply the effect through public contracts, e.g. a DamageableComponent of the target.
	return {"ok": true}
