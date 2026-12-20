class_name Ownership
extends RefCounted
## Ownership (M9-03): the canonical owner identity and the structured reason codes of an ownership
## change.
##
## An owner is a team id: a plain int, the same value as `BaseEntity.team`, `RTSController.team`,
## `Command.team` and the simulation's team column. It is never a Node or a faction class. NEUTRAL (-1)
## is the explicit "unowned" owner: it is the only negative value, and no controller, selection or
## command manager can have it, so neutral entities are never selectable or commandable by a team and
## are never friendly to anyone. Whether NEUTRAL is hostile is game policy, not core.

## The explicit unowned/neutral owner.
const NEUTRAL := -1

## Highest team id the simulation's team column (u16) can hold; NEUTRAL has no column value.
const MAX_TEAM := 0xFFFE

const REASON_NULL_REQUEST := "null_request"
const REASON_INVALID_OWNER := "invalid_owner"
const REASON_TARGET_MISSING := "target_missing"
## The target is live but is not a Node entity with a `team` property (for example a simulated unit).
const REASON_NOT_OWNABLE := "not_ownable"
## The actor was given but is stale or unknown (an actor-less request is allowed).
const REASON_ACTOR_MISSING := "actor_missing"
## The target already has the requested owner; nothing to commit.
const REASON_UNCHANGED := "unchanged"
## The request's `expected_owner` is not the target's current owner (a stale request).
const REASON_OWNER_MISMATCH := "owner_mismatch"
## The request's `expected_revision` is not the target's current revision: it changed since the requester looked.
const REASON_REVISION_MISMATCH := "revision_mismatch"
## An earlier request of the same commit already changed this target (first request wins).
const REASON_CONFLICT := "conflict"
## The request was valid but another request of an atomic batch was not, so nothing was applied.
const REASON_BATCH_ABORTED := "batch_aborted"
## A game policy refused the change; the policy's own code is in OwnershipResult.detail.
const REASON_POLICY := "policy_rejected"


## True for NEUTRAL or a team id the simulation can hold.
static func is_valid_owner(owner_id: int) -> bool:
	return owner_id == NEUTRAL or (owner_id >= 0 and owner_id <= MAX_TEAM)


static func is_neutral(owner_id: int) -> bool:
	return owner_id == NEUTRAL
