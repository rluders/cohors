class_name OwnershipResult
extends RefCounted
## OwnershipResult (M9-03): the one authoritative outcome of an OwnershipRequest.

var accepted := false
## "" when accepted, otherwise one of the Ownership.REASON_* codes.
var reason := ""
## The policy's own code when `reason` is Ownership.REASON_POLICY, otherwise "".
var detail := ""
var target: int = EntityId.INVALID
var actor: int = EntityId.INVALID
## The owner before the change (Ownership.NEUTRAL when unknown because the target was missing).
var previous_owner: int = Ownership.NEUTRAL
## The owner after the change; equals previous_owner when rejected.
var new_owner: int = Ownership.NEUTRAL
## The simulation tick the result belongs to (OwnershipService.tick at commit).
var tick := 0
