class_name OwnershipRequest
extends RefCounted
## OwnershipRequest (M9-03): one ask to change who owns an entity. Core checks identity and basic
## invariants; whether the change is allowed (capture time, actor type, immunity, cost) is the game's
## OwnershipPolicy. `payload` is opaque to core and is passed through to the policy and the event.

const ANY_OWNER := -2
## Default for `expected_revision`: do not check the target's revision.
const ANY_REVISION := -2

## The entity that causes the change (an engineer, a converter), or EntityId.INVALID for a scripted
## change with no actor. A given but stale actor rejects the request.
var actor: int = EntityId.INVALID
## The entity that changes owner.
var target: int = EntityId.INVALID
## The owner after the change: a team id or Ownership.NEUTRAL.
var new_owner: int = Ownership.NEUTRAL
## When not ANY_OWNER, the owner the requester saw; a different current owner rejects the request.
var expected_owner: int = ANY_OWNER
## When not ANY_REVISION, the target's OwnershipService.revision_of() when the requester looked; any later
## change of that target (even back to the same owner) rejects the request.
var expected_revision: int = ANY_REVISION
## Game data for the policy; core never reads it.
var payload: Variant = null


static func create(target_id: int, new_owner_id: int, actor_id: int = EntityId.INVALID, data: Variant = null,
		expected: int = ANY_OWNER, expected_rev: int = ANY_REVISION) -> OwnershipRequest:
	var request := OwnershipRequest.new()
	request.target = target_id
	request.new_owner = new_owner_id
	request.actor = actor_id
	request.payload = data
	request.expected_owner = expected
	request.expected_revision = expected_rev
	return request
