class_name GameEvents
extends RefCounted
## The first domain events (M1-04) and what each one requires. Use these constants at call sites.
##
## E-01 entity lifecycle    ENTITY_SPAWNED, ENTITY_DESPAWNED                 subject required
## E-02 selection           ENTITY_SELECTED, ENTITY_DESELECTED                subject required
##                          SELECTION_CHANGED                                 payload.selected: Array of
##                                                                            EntityId (may be empty)
## E-03 orders              ORDER_ISSUED, ORDER_COMPLETED                     subject (recipient) required
##                          ORDER_QUEUED, ORDER_STARTED, ORDER_CANCELLED      subject required; payload.order_id,
##                                                                            payload.sequence (M8-02); CANCELLED
##                                                                            also payload.reason
##                          ORDER_EXECUTION_FAILED                            subject, payload.reason, order_id,
##                                                                            sequence: an accepted order failed
##                          ORDER_FAILED                                      payload.reason: String; subject
##                                                                            when the order had a recipient
## E-04 combat             DAMAGE_APPLIED                                    subject (target) required;
##                                                                            payload.amount: int; other = source
##                          ENTITY_DESTROYED                                  subject required; other = killer
## E-05 economy            RESOURCE_COLLECTED                                subject (the node) required;
##                                                                            other (the collector, or
##                                                                            INVALID); payload.amount: int
##                                                                            (>0), payload.remaining: int,
##                                                                            payload.resource_type: String
##                          RESOURCE_DEPLETED                                 subject required;
##                                                                            payload.resource_type: String
## E-06 production         PRODUCTION_QUEUED, PRODUCTION_STARTED,             subject (the producer) required;
##                          PRODUCTION_PROGRESS, PRODUCTION_COMPLETED         payload.kind: String; QUEUED adds
##                                                                            index, PROGRESS adds progress
##                                                                            (0..1), COMPLETED adds scene
## E-07 vision (M5-03)      VISION_CHANGED, ENTITY_REVEALED, ENTITY_HIDDEN     one event per team and tick;
##                                                                            payload.tick, payload.team; no subject
## E-11 ownership (M9-03)  OWNERSHIP_CHANGED                                 subject (the entity) required; other =
##                                                                            the actor or INVALID; payload.previous_owner,
##                                                                            payload.new_owner (team ids, -1 = neutral),
##                                                                            payload.tick, payload.revision: int
## E-10 framework           MODULE_REGISTERED                                 payload.module: String
##                          MODULE_WARNING                                    payload.module, payload.message
## Custom events: any other non-empty name is accepted; subclass GameEvent and override validate()
## to add requirements.

const ENTITY_SPAWNED := &"entity_spawned"
const ENTITY_DESPAWNED := &"entity_despawned"
const ENTITY_SELECTED := &"entity_selected"
const ENTITY_DESELECTED := &"entity_deselected"
const SELECTION_CHANGED := &"selection_changed"
const ORDER_ISSUED := &"order_issued"
const ORDER_COMPLETED := &"order_completed"
const ORDER_QUEUED := &"order_queued"
const ORDER_STARTED := &"order_started"
const ORDER_CANCELLED := &"order_cancelled"
## An accepted order that could not be carried out (e.g. no route). ORDER_FAILED stays "refused".
const ORDER_EXECUTION_FAILED := &"order_execution_failed"
const ORDER_FAILED := &"order_failed"
const DAMAGE_APPLIED := &"damage_applied"
const ENTITY_DESTROYED := &"entity_destroyed"
const RESOURCE_COLLECTED := &"resource_collected"
const RESOURCE_DEPLETED := &"resource_depleted"
const PRODUCTION_QUEUED := &"production_queued"
const PRODUCTION_STARTED := &"production_started"
const PRODUCTION_PROGRESS := &"production_progress"
const PRODUCTION_COMPLETED := &"production_completed"
const VISION_CHANGED := &"vision_changed"
const ENTITY_REVEALED := &"entity_revealed"
const ENTITY_HIDDEN := &"entity_hidden"
const OWNERSHIP_CHANGED := &"ownership_changed"
const MODULE_REGISTERED := &"module_registered"
const MODULE_WARNING := &"module_warning"

const DOMAINS := {
	&"entity": [ENTITY_SPAWNED, ENTITY_DESPAWNED],
	&"selection": [ENTITY_SELECTED, ENTITY_DESELECTED, SELECTION_CHANGED],
	&"orders": [ORDER_ISSUED, ORDER_COMPLETED, ORDER_FAILED, ORDER_QUEUED, ORDER_STARTED, ORDER_CANCELLED, ORDER_EXECUTION_FAILED],
	&"combat": [DAMAGE_APPLIED, ENTITY_DESTROYED],
	&"economy": [RESOURCE_COLLECTED, RESOURCE_DEPLETED],
	&"production": [PRODUCTION_QUEUED, PRODUCTION_STARTED, PRODUCTION_PROGRESS, PRODUCTION_COMPLETED],
	&"vision": [VISION_CHANGED, ENTITY_REVEALED, ENTITY_HIDDEN],
	&"ownership": [OWNERSHIP_CHANGED],
	&"framework": [MODULE_REGISTERED, MODULE_WARNING],
}

const _NEEDS_SUBJECT: Array[StringName] = [
	ENTITY_SPAWNED, ENTITY_DESPAWNED, ENTITY_SELECTED, ENTITY_DESELECTED,
	ORDER_ISSUED, ORDER_COMPLETED, ORDER_QUEUED, ORDER_STARTED, ORDER_CANCELLED, ORDER_EXECUTION_FAILED, DAMAGE_APPLIED, ENTITY_DESTROYED,
	RESOURCE_COLLECTED, RESOURCE_DEPLETED,
	PRODUCTION_QUEUED, PRODUCTION_STARTED, PRODUCTION_PROGRESS, PRODUCTION_COMPLETED,
	OWNERSHIP_CHANGED,
]


static func all() -> Array[StringName]:
	var names: Array[StringName] = []
	for domain: StringName in DOMAINS:
		for event_name: StringName in DOMAINS[domain]:
			names.append(event_name)
	return names


## "" when `event` meets the requirements of its known name (unknown names have none).
static func check_requirements(event: GameEvent) -> String:
	if event.name in _NEEDS_SUBJECT and not EntityId.is_valid(event.subject):
		return "%s needs a valid subject EntityId" % event.name
	if event.name == SELECTION_CHANGED and not event.payload.get("selected") is Array:
		return "%s needs payload.selected (Array of EntityId)" % event.name
	if event.name == DAMAGE_APPLIED and not event.payload.get("amount") is int:
		return "%s needs payload.amount (int)" % event.name
	if event.name in [ORDER_FAILED, ORDER_EXECUTION_FAILED] and not event.payload.get("reason") is String:
		return "%s needs payload.reason (String)" % event.name
	if event.name in [RESOURCE_COLLECTED, RESOURCE_DEPLETED] and not event.payload.get("resource_type") is String:
		return "%s needs payload.resource_type (String)" % event.name
	if event.name == RESOURCE_COLLECTED and not (event.payload.get("amount") is int and event.payload["amount"] > 0):
		return "%s needs payload.amount (int > 0)" % event.name
	if event.name in [VISION_CHANGED, ENTITY_REVEALED, ENTITY_HIDDEN] \
			and not (event.payload.get("tick") is int and event.payload.get("team") is int):
		return "%s needs payload.tick (int) and payload.team (int)" % event.name
	if event.name == OWNERSHIP_CHANGED and not (event.payload.get("previous_owner") is int
			and event.payload.get("new_owner") is int and event.payload.get("tick") is int and event.payload.get("revision") is int):
		return "%s needs payload.previous_owner, new_owner, tick and revision (int)" % event.name
	if event.name in [MODULE_REGISTERED, MODULE_WARNING] and not event.payload.get("module") is String:
		return "%s needs payload.module (String)" % event.name
	if event.name == MODULE_WARNING and not event.payload.get("message") is String:
		return "%s needs payload.message (String)" % event.name
	return ""
