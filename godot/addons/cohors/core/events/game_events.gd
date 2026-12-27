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
##                                                                            payload.amount: int; other = source;
##                                                                            also overkill, remaining, damage_type
##                                                                            (StringName, &"" = untyped), kind
##                                                                            (DamageableComponent.DamageSource)
##                          ENTITY_DESTROYED                                  subject required; other = killer;
##                                                                            payload.damage_type, kind (killing hit;
##                                                                            for a downed entity the hit that put it
##                                                                            down), downed: bool, cause (#455:
##                                                                            "bled_out", "finished", #478:
##                                                                            "component_removed"; "" otherwise),
##                                                                            finished_by (EntityId or INVALID)
##                          ENTITY_DOWNED, ENTITY_RESCUED (#455)              subject required; DOWNED: other = source,
##                                                                            payload.damage_type, kind; RESCUED: other
##                                                                            = rescuer, payload.health: int
##                          DAMAGE_ABSORBED (#378)                            subject (target) required; other =
##                                                                            source; payload.amount, layer,
##                                                                            remaining: int (one per layer hit),
##                                                                            damage_type, kind (of the hit, #393)
##                          SHIELD_BROKEN, SHIELD_RESTORED (#378)             subject required; payload.layer: int;
##                                                                            BROKEN: other = source, payload
##                                                                            damage_type, kind (#393)
##                          MAX_HEALTH_CHANGED (#445)                         subject required; payload.max_health,
##                                                                            current_health, previous_max_health,
##                                                                            previous_health: int
## E-05 economy            RESOURCE_COLLECTED                                subject (the node) required;
##                                                                            other (the collector, or
##                                                                            INVALID); payload.amount: int
##                                                                            (>0), payload.remaining: int,
##                                                                            payload.resource_type: String
##                          RESOURCE_DEPLETED                                 subject required;
##                                                                            payload.resource_type: String
##                          POPULATION_CHANGED (#343)                         no subject; payload.team, used,
##                                                                            capacity: int
##                          STOCK_CHANGED (#406)                              no subject; payload.team: int (-1 =
##                                                                            no team), type: String, amount: int
##                                                                            (new), delta: int (signed, never 0)
## E-06 production         PRODUCTION_QUEUED, PRODUCTION_STARTED,             subject (the producer) required;
##                          PRODUCTION_PROGRESS, PRODUCTION_COMPLETED,        payload.kind: String; QUEUED adds
##                          PRODUCTION_BLOCKED (#343),                        index, PROGRESS adds progress
##                          PRODUCTION_CANCELLED (#412)                       (0..1), COMPLETED adds scene,
##                                                                            exit_position, rally (#344);
##                                                                            CANCELLED adds index
## E-07 vision (M5-03)      VISION_CHANGED, ENTITY_REVEALED, ENTITY_HIDDEN     one event per team and tick;
##                                                                            payload.tick, payload.team; no subject
## E-11 ownership (M9-03)  OWNERSHIP_CHANGED                                 subject (the entity) required; other =
##                                                                            the actor or INVALID; payload.previous_owner,
##                                                                            payload.new_owner (team ids, -1 = neutral),
##                                                                            payload.tick, payload.revision: int
## E-12 debug (#403)        CONSOLE_COMMAND                                   no subject; payload.line, command:
##                                                                            String, args: Array of String, ok:
##                                                                            bool, output: String; one per line run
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
## An absorption layer (shield, barrier) took part of a hit. DAMAGE_APPLIED stays "health removed".
const DAMAGE_ABSORBED := &"damage_absorbed"
const SHIELD_BROKEN := &"shield_broken"
const SHIELD_RESTORED := &"shield_restored"
## A downed-capable entity's health reached zero: it is down (DownedComponent, #455), not destroyed.
const ENTITY_DOWNED := &"entity_downed"
## A downed entity was rescued and is back with part of its health.
const ENTITY_RESCUED := &"entity_rescued"
## The maximum health changed (DamageableComponent.set_max_health); current health may have moved with it.
const MAX_HEALTH_CHANGED := &"max_health_changed"
const RESOURCE_COLLECTED := &"resource_collected"
const RESOURCE_DEPLETED := &"resource_depleted"
const POPULATION_CHANGED := &"population_changed"
## A stock's amount of one type changed: one event per deposit or withdrawal (EconomyModule.stock_changed).
const STOCK_CHANGED := &"stock_changed"
const PRODUCTION_QUEUED := &"production_queued"
const PRODUCTION_STARTED := &"production_started"
const PRODUCTION_PROGRESS := &"production_progress"
const PRODUCTION_COMPLETED := &"production_completed"
## The head item waits for population capacity; PRODUCTION_STARTED follows when it fits.
const PRODUCTION_BLOCKED := &"production_blocked"
## An item left the queue unfinished: ProductionComponent.cancel(), or the producer freed while its head item
## waited for population (index 0); payload.index is where it was (#412).
const PRODUCTION_CANCELLED := &"production_cancelled"
const VISION_CHANGED := &"vision_changed"
const ENTITY_REVEALED := &"entity_revealed"
const ENTITY_HIDDEN := &"entity_hidden"
const OWNERSHIP_CHANGED := &"ownership_changed"
## A developer console line was run (DevConsole, #403): what was typed and what it answered.
const CONSOLE_COMMAND := &"console_command"
const MODULE_REGISTERED := &"module_registered"
const MODULE_WARNING := &"module_warning"

const DOMAINS := {
	&"entity": [ENTITY_SPAWNED, ENTITY_DESPAWNED],
	&"selection": [ENTITY_SELECTED, ENTITY_DESELECTED, SELECTION_CHANGED],
	&"orders": [ORDER_ISSUED, ORDER_COMPLETED, ORDER_FAILED, ORDER_QUEUED, ORDER_STARTED, ORDER_CANCELLED, ORDER_EXECUTION_FAILED],
	&"combat": [DAMAGE_APPLIED, ENTITY_DESTROYED, DAMAGE_ABSORBED, SHIELD_BROKEN, SHIELD_RESTORED, ENTITY_DOWNED, ENTITY_RESCUED, MAX_HEALTH_CHANGED],
	&"economy": [RESOURCE_COLLECTED, RESOURCE_DEPLETED, POPULATION_CHANGED, STOCK_CHANGED],
	&"production": [PRODUCTION_QUEUED, PRODUCTION_STARTED, PRODUCTION_PROGRESS, PRODUCTION_COMPLETED, PRODUCTION_BLOCKED, PRODUCTION_CANCELLED],
	&"vision": [VISION_CHANGED, ENTITY_REVEALED, ENTITY_HIDDEN],
	&"ownership": [OWNERSHIP_CHANGED],
	&"framework": [MODULE_REGISTERED, MODULE_WARNING],
	&"debug": [CONSOLE_COMMAND],
}

const _NEEDS_SUBJECT: Array[StringName] = [
	ENTITY_SPAWNED, ENTITY_DESPAWNED, ENTITY_SELECTED, ENTITY_DESELECTED,
	ORDER_ISSUED, ORDER_COMPLETED, ORDER_QUEUED, ORDER_STARTED, ORDER_CANCELLED, ORDER_EXECUTION_FAILED, DAMAGE_APPLIED, ENTITY_DESTROYED,
	DAMAGE_ABSORBED, SHIELD_BROKEN, SHIELD_RESTORED, ENTITY_DOWNED, ENTITY_RESCUED, MAX_HEALTH_CHANGED,
	RESOURCE_COLLECTED, RESOURCE_DEPLETED,
	PRODUCTION_QUEUED, PRODUCTION_STARTED, PRODUCTION_PROGRESS, PRODUCTION_COMPLETED, PRODUCTION_BLOCKED,
	PRODUCTION_CANCELLED, OWNERSHIP_CHANGED,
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
	if event.name == DAMAGE_ABSORBED and not (event.payload.get("amount") is int
			and event.payload.get("layer") is int and event.payload.get("remaining") is int):
		return "%s needs payload.amount, layer and remaining (int)" % event.name
	if event.name in [SHIELD_BROKEN, SHIELD_RESTORED] and not event.payload.get("layer") is int:
		return "%s needs payload.layer (int)" % event.name
	if event.name == MAX_HEALTH_CHANGED and not (event.payload.get("max_health") is int
			and event.payload.get("current_health") is int and event.payload.get("previous_max_health") is int
			and event.payload.get("previous_health") is int):
		return "%s needs payload.max_health, current_health, previous_max_health and previous_health (int)" % event.name
	if event.name in [ORDER_FAILED, ORDER_EXECUTION_FAILED] and not event.payload.get("reason") is String:
		return "%s needs payload.reason (String)" % event.name
	if event.name in [RESOURCE_COLLECTED, RESOURCE_DEPLETED] and not event.payload.get("resource_type") is String:
		return "%s needs payload.resource_type (String)" % event.name
	if event.name == RESOURCE_COLLECTED and not (event.payload.get("amount") is int and event.payload["amount"] > 0):
		return "%s needs payload.amount (int > 0)" % event.name
	if event.name == POPULATION_CHANGED and not (event.payload.get("team") is int
			and event.payload.get("used") is int and event.payload.get("capacity") is int):
		return "%s needs payload.team, used and capacity (int)" % event.name
	if event.name == STOCK_CHANGED and not (event.payload.get("team") is int and event.payload.get("type") is String
			and event.payload.get("amount") is int and event.payload.get("delta") is int and event.payload["delta"] != 0):
		return "%s needs payload.team, amount and delta (int, delta != 0) and type (String)" % event.name
	if event.name in [VISION_CHANGED, ENTITY_REVEALED, ENTITY_HIDDEN] \
			and not (event.payload.get("tick") is int and event.payload.get("team") is int):
		return "%s needs payload.tick (int) and payload.team (int)" % event.name
	if event.name == OWNERSHIP_CHANGED and not (event.payload.get("previous_owner") is int
			and event.payload.get("new_owner") is int and event.payload.get("tick") is int and event.payload.get("revision") is int):
		return "%s needs payload.previous_owner, new_owner, tick and revision (int)" % event.name
	if event.name == CONSOLE_COMMAND and not (event.payload.get("line") is String and event.payload.get("command") is String
			and event.payload.get("args") is Array and event.payload.get("ok") is bool and event.payload.get("output") is String):
		return "%s needs payload.line, command, output (String), args (Array) and ok (bool)" % event.name
	if event.name in [MODULE_REGISTERED, MODULE_WARNING] and not event.payload.get("module") is String:
		return "%s needs payload.module (String)" % event.name
	if event.name == MODULE_WARNING and not event.payload.get("message") is String:
		return "%s needs payload.message (String)" % event.name
	return ""
