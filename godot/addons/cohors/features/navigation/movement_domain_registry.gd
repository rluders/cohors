class_name MovementDomainRegistry
extends RefCounted
## MovementDomainRegistry (M11-01): the set of registered MovementDomains. A new registry already holds
## the ground domain, so a game that never registers anything keeps the ground-only behaviour.
## Ids are unique and listed in sorted order, so iteration is deterministic.

var _domains: Dictionary = {}


func _init() -> void:
	_domains[MovementDomain.GROUND] = MovementDomain.make(MovementDomain.GROUND)


## Registers a domain. False (with a warning) when it is invalid or its id is taken.
func register(domain: MovementDomain) -> bool:
	if domain == null or not domain.is_valid():
		push_warning("MovementDomainRegistry: invalid MovementDomain (%s)" % (", ".join(domain.get_warnings()) if domain != null else "null"))
		return false
	if _domains.has(domain.id):
		push_warning("MovementDomainRegistry: domain '%s' is already registered" % domain.id)
		return false
	_domains[domain.id] = domain
	return true


func has(id: StringName) -> bool:
	return _domains.has(id)


func get_domain(id: StringName) -> MovementDomain:
	return _domains.get(id)


## Registered ids, sorted.
func ids() -> Array[StringName]:
	var list: Array[StringName] = []
	for id: StringName in _domains:
		list.append(id)
	list.sort_custom(sort_ids)
	return list


## Orders ids by their text. StringName's own sort compares by identity, which varies between runs.
static func sort_ids(a: StringName, b: StringName) -> bool:
	return String(a) < String(b)
