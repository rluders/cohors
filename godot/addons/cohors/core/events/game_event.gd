class_name GameEvent
extends Resource
## GameEvent (C-04, M1-04): the envelope every gameplay event travels in on an EventChannel.
##
## Kept small on purpose; subclass it to add typed fields without breaking the base. Names are
## constants in GameEvents, never raw strings at call sites. Entity fields hold EntityId ints
## (C-01); EntityId.INVALID means "none".

## Which event this is, e.g. GameEvents.ENTITY_SPAWNED.
@export var name: StringName
## The entity the event is about, or EntityId.INVALID.
@export var subject: int = EntityId.INVALID
## A second entity (target, attacker, container), or EntityId.INVALID.
@export var other: int = EntityId.INVALID
## A world position (Vector2/Vector3) or another target value; null when unused.
@export var target: Variant = null
## Event-specific data with String or StringName keys.
@export var payload: Dictionary = {}


static func create(event_name: StringName, subject_id: int = EntityId.INVALID, other_id: int = EntityId.INVALID,
		target_value: Variant = null, data: Dictionary = {}) -> GameEvent:
	var event := GameEvent.new()
	event.name = event_name
	event.subject = subject_id
	event.other = other_id
	event.target = target_value
	event.payload = data
	return event


## "" when the event is well formed, otherwise the reason. Checks the envelope, then the requirements
## GameEvents declares for known names.
func validate() -> String:
	if name.is_empty():
		return "event has no name"
	for field: String in ["subject", "other"]:
		var id: int = get(field)
		if id != EntityId.INVALID and not EntityId.is_valid(id):
			return "%s.%s is a malformed EntityId (%s)" % [name, field, EntityId.to_hex(id)]
	for key: Variant in payload:
		if not (key is String or key is StringName):
			return "%s.payload key %s is not a string" % [name, str(key)]
	return GameEvents.check_requirements(self)
