class_name OwnershipPolicy
extends RefCounted
## OwnershipPolicy (M9-03): the game's seam for who may change what. check() returns "" to allow or
## a game-defined code to refuse (reported as Ownership.REASON_POLICY with the code in
## OwnershipResult.detail). It reads the world through the view and must not mutate anything. The
## default allows every change; capture duration, actor requirements, immunity and costs live in
## subclasses, outside the framework.


func check(_request: OwnershipRequest, _current_owner: int, _world: EntityRegistryView) -> String:
	return ""
