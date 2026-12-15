class_name GameEvents
extends RefCounted
## The first domain events (M1-04) and what each one requires. Use these constants at call sites.
##
## E-01 entity lifecycle    ENTITY_SPAWNED, ENTITY_DESPAWNED                 subject required
## E-02 selection           ENTITY_SELECTED, ENTITY_DESELECTED                subject required
##                          SELECTION_CHANGED                                 payload.selected: Array of
##                                                                            EntityId (may be empty)
## E-03 orders              ORDER_ISSUED, ORDER_COMPLETED                     subject (recipient) required
##                          ORDER_FAILED                                      payload.reason: String; subject
##                                                                            when the order had a recipient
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
const ORDER_FAILED := &"order_failed"
const MODULE_REGISTERED := &"module_registered"
const MODULE_WARNING := &"module_warning"

const DOMAINS := {
	&"entity": [ENTITY_SPAWNED, ENTITY_DESPAWNED],
	&"selection": [ENTITY_SELECTED, ENTITY_DESELECTED, SELECTION_CHANGED],
	&"orders": [ORDER_ISSUED, ORDER_COMPLETED, ORDER_FAILED],
	&"framework": [MODULE_REGISTERED, MODULE_WARNING],
}

const _NEEDS_SUBJECT: Array[StringName] = [
	ENTITY_SPAWNED, ENTITY_DESPAWNED, ENTITY_SELECTED, ENTITY_DESELECTED,
	ORDER_ISSUED, ORDER_COMPLETED,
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
	if event.name == ORDER_FAILED and not event.payload.get("reason") is String:
		return "%s needs payload.reason (String)" % event.name
	if event.name in [MODULE_REGISTERED, MODULE_WARNING] and not event.payload.get("module") is String:
		return "%s needs payload.module (String)" % event.name
	if event.name == MODULE_WARNING and not event.payload.get("message") is String:
		return "%s needs payload.message (String)" % event.name
	return ""
