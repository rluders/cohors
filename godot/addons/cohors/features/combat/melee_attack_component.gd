@tool
@icon("res://addons/cohors/icons/melee_attack.svg")
extends AttackComponent
class_name MeleeAttackComponent
## Melee facade (M6-02): attacks a target in `attack_range` through the shared C# rules.

## Emitted with the health actually removed when an attack lands (kept for one milestone).
signal applied_damage(damage: int)


## Attacks `target` once; returns the health removed, or 0 when the attack was refused.
func attack(target: Node) -> int:
	var real_damage := try_attack(target)
	if real_damage > 0:
		applied_damage.emit(real_damage)
	return real_damage


# Target acquisition (#339) strikes through `attack`, so applied_damage fires too.
func _attack_acquired(target: Node) -> void:
	attack(target)
