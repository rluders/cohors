class_name OwnershipService
extends RefCounted
## OwnershipService (M9-03): validates and commits ownership changes of a world's entities.
##
## Requests are queued with submit() and applied by commit(), which the world calls once at a
## simulation tick boundary, so nothing observes an entity between two owners. Each request is validated
## against the world as it is when its turn comes, in submission order, so the first request for a
## target wins and a later one for the same target in the same commit is rejected as REASON_CONFLICT.
## commit() has per-request semantics (a rejected request does not stop the others); commit_atomic()
## applies the whole queue or nothing.
##
## A rejected request changes nothing: validation finishes before the single write of `team`. After
## the write, and only then, `revision` is incremented, OWNERSHIP_CHANGED is emitted on `events`
## (one per accepted request) and `ownership_changed` is signalled. Team-indexed systems either
## subscribe to the event or poll `revision`; the existing ones read `entity.team` when they next run
## and need nothing else (see docs/ownership.md).

## Emitted once per accepted request, after the entity holds its new owner.
signal ownership_changed(result: OwnershipResult)

## Optional channel for OWNERSHIP_CHANGED.
var events: EventChannel
## Optional game rules; null allows every valid change.
var policy: OwnershipPolicy
## The tick stamped on results and events; the world sets it before commit().
var tick := 0
## Incremented once per accepted change; caches keyed by owner compare it to know they are stale.
var revision := 0

var _registry: EntityRegistry
## Accepted changes per target, so a request can detect "changed and changed back".
var _target_revisions := {}
var _pending: Array[OwnershipRequest] = []


func _init(registry: EntityRegistry, channel: EventChannel = null, game_policy: OwnershipPolicy = null) -> void:
	_registry = registry
	events = channel
	policy = game_policy


## Queues `request` for the next commit.
func submit(request: OwnershipRequest) -> void:
	_pending.append(request)


func pending_count() -> int:
	return _pending.size()


## The current owner of `id`: a team id, Ownership.NEUTRAL, or null when `id` is not an ownable live entity.
func owner_of(id: int) -> Variant:
	var entity := _ownable(id)
	return entity.get("team") if entity != null else null


## How many ownership changes `id` has had through this service (0 when never changed).
func revision_of(id: int) -> int:
	return _target_revisions.get(id, 0)


## Validates and applies every queued request in submission order and returns one result each.
func commit() -> Array[OwnershipResult]:
	var requests := _pending
	_pending = []
	var results: Array[OwnershipResult] = []
	var changed := {}
	for request in requests:
		var result := _validate(request, changed)
		if result.accepted:
			changed[request.target] = true
			_apply(request, result)
		results.append(result)
	for result in results:
		if result.accepted:
			_announce(result)
	return results


## Applies the whole queue or none of it. When any request is rejected, nothing changes and every
## result is rejected: the offending ones with their own reason, the others as REASON_BATCH_ABORTED.
func commit_atomic() -> Array[OwnershipResult]:
	var requests := _pending
	_pending = []
	var results: Array[OwnershipResult] = []
	var changed := {}
	var all_ok := true
	for request in requests:
		var result := _validate(request, changed)
		if result.accepted:
			changed[request.target] = true
		else:
			all_ok = false
		results.append(result)
	if not all_ok:
		for result in results:
			if result.accepted:
				result.accepted = false
				result.reason = Ownership.REASON_BATCH_ABORTED
				result.new_owner = result.previous_owner
		return results
	for i in requests.size():
		_apply(requests[i], results[i])
	for result in results:
		_announce(result)
	return results


func _ownable(id: int) -> Object:
	var entity := _registry.resolve(id) if _registry != null else null
	return entity if entity != null and "team" in entity else null


func _validate(request: OwnershipRequest, changed: Dictionary) -> OwnershipResult:
	var result := _check(request, changed)
	if not result.accepted:
		result.new_owner = result.previous_owner  # a rejected request changes nothing
	return result


func _check(request: OwnershipRequest, changed: Dictionary) -> OwnershipResult:
	var result := OwnershipResult.new()
	result.tick = tick
	if request == null:
		result.reason = Ownership.REASON_NULL_REQUEST
		return result
	result.target = request.target
	result.actor = request.actor
	result.new_owner = request.new_owner
	if not Ownership.is_valid_owner(request.new_owner) or not (request.expected_owner == OwnershipRequest.ANY_OWNER
			or Ownership.is_valid_owner(request.expected_owner)):
		result.reason = Ownership.REASON_INVALID_OWNER
		return result
	if _registry == null or not _registry.contains(request.target):
		result.reason = Ownership.REASON_TARGET_MISSING
		return result
	var entity := _ownable(request.target)
	if entity == null:
		result.reason = Ownership.REASON_NOT_OWNABLE
		return result
	result.previous_owner = entity.get("team")
	result.new_owner = result.previous_owner
	if request.actor != EntityId.INVALID and not _registry.contains(request.actor):
		result.reason = Ownership.REASON_ACTOR_MISSING
		return result
	if changed.has(request.target):
		result.reason = Ownership.REASON_CONFLICT
		return result
	if request.expected_owner != OwnershipRequest.ANY_OWNER and request.expected_owner != result.previous_owner:
		result.reason = Ownership.REASON_OWNER_MISMATCH
		return result
	if request.expected_revision != OwnershipRequest.ANY_REVISION and request.expected_revision != revision_of(request.target):
		result.reason = Ownership.REASON_REVISION_MISMATCH
		return result
	if request.new_owner == result.previous_owner:
		result.reason = Ownership.REASON_UNCHANGED
		return result
	if policy != null:
		var refusal := policy.check(request, result.previous_owner, _registry.view())
		if not refusal.is_empty():
			result.reason = Ownership.REASON_POLICY
			result.detail = refusal
			return result
	result.accepted = true
	result.new_owner = request.new_owner
	return result


## The single mutation of a transfer. Entities are resolved again because validation ran earlier in the
## same commit; a request validated here cannot have been invalidated, since policies and the registry
## are read-only during commit.
func _apply(request: OwnershipRequest, result: OwnershipResult) -> void:
	_ownable(request.target).set("team", result.new_owner)
	revision += 1
	_target_revisions[request.target] = revision_of(request.target) + 1


func _announce(result: OwnershipResult) -> void:
	ownership_changed.emit(result)
	if events != null:
		events.emit(GameEvent.create(GameEvents.OWNERSHIP_CHANGED, result.target, result.actor, null, {
			"previous_owner": result.previous_owner,
			"new_owner": result.new_owner,
			"tick": result.tick,
			"revision": revision,
			"target_revision": revision_of(result.target),
		}))
