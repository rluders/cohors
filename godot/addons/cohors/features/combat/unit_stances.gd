class_name UnitStances
## Unit stances and acquisition actions (#339), the GDScript side of the C# UnitStance / StanceAction used by
## TargetAcquisitionBridge. The values are stable: saved data refers to them.
##
## - AGGRESSIVE: scans its acquisition radius and chases a target within its leash + weapon range of the anchor.
## - DEFENSIVE: scans its weapon range, returns fire (`notify_attacked`) and chases within the shorter
##   defensive leash.
## - HOLD: fires only at targets in weapon range of where it stands; never moves.
## - PASSIVE: never acquires, never returns fire.

enum Stance { AGGRESSIVE = 0, DEFENSIVE = 1, HOLD = 2, PASSIVE = 3 }

## IDLE: stand still. ATTACK: the target is in weapon range. CHASE: move toward the target.
## RETURN: walk back to the anchor after a dropped chase.
enum Action { IDLE = 0, ATTACK = 1, CHASE = 2, RETURN = 3 }


## The order a unit carries out (#340), the C# UnitOrderMode; set with TargetAcquisitionBridge.set_order_mode.
## NONE: the stance decides. ATTACK_MOVE: acquire aggressively whatever the stance; the leash is measured from
## where the unit left its route and IDLE means "go on with the route" (no RETURN). HOLD: act as the HOLD stance
## until the next order.
enum Order { NONE = 0, ATTACK_MOVE = 1, HOLD = 2 }


## The stance name ("aggressive", ...) of a Stance value, or "" for an unknown one.
static func name_of(stance: int) -> String:
	return Stance.find_key(stance).to_lower() if Stance.values().has(stance) else ""
