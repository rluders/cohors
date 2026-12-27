@tool
@icon("res://addons/cohors/icons/catalog.svg")
class_name Catalog
extends Resource
## What a game can make and do (#405): an ordered list of CatalogEntry records, looked up by id and by
## producer kind. One Catalog is the data the runtime (ProductionComponent.request_entry, the
## RequirementModule) and the editor read, so both agree.
##
## Validation (get_warnings(), reported by CohorsValidation): null entries, empty and duplicate ids,
## `requires` naming neither an entry nor a custom requirement, cycles through `requires`, and a unit
## or building without a scene. Lookups return the first entry with an id.
##
## Requirements: register_requirements() defines one RequirementModule requirement per entry, under
## the entry's id: all of its `requires` must pass. Another entry's id passes when the context lists it
## in "unlocked" (an `unlocked` predicate); a custom id inlines its definition from `requirements`.

## Entries in display order.
@export var entries: Array[CatalogEntry] = []
## Custom requirement ids an entry's `requires` may name, each a RequirementModule definition
## Dictionary, e.g. {&"age_2": {"type": "integer_at_least", "key": "age", "value": 2}}.
@export var requirements: Dictionary[StringName, Dictionary] = {}


## The first entry with `id`, or null.
func get_entry(id: StringName) -> CatalogEntry:
	for entry in entries:
		if entry != null and entry.id == id:
			return entry
	return null


func has_entry(id: StringName) -> bool:
	return get_entry(id) != null


## The entries `producer_kind` may make (CatalogEntry.producer_kinds), in catalog order.
func get_entries_for_producer(producer_kind: StringName) -> Array[CatalogEntry]:
	var found: Array[CatalogEntry] = []
	for entry in entries:
		if entry != null and entry.is_made_by(producer_kind):
			found.append(entry)
	return found


## Every problem of the catalog, in entry order. Empty when it is valid.
func get_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	for i in entries.size():
		warnings.append_array(_entry_warnings(i))
	warnings.append_array(_cycle_warnings())
	return warnings


## The problems get_warnings() reports for entries[index]: its own (empty, no id, duplicate id, unknown
## `requires`, no scene) and every cycle through it. The editor data table (#411) shows them on the entry's row.
func get_entry_warnings(index: int) -> PackedStringArray:
	if index < 0 or index >= entries.size():
		return PackedStringArray()
	var warnings := _entry_warnings(index)
	var entry := entries[index]
	if entry != null and not entry.id.is_empty():
		for cycle in _cycles():
			if String(entry.id) in cycle:
				warnings.append(_cycle_message(cycle))
	return warnings


## The RequirementModule definition of `entry`: {"type": "all", "children": [...]}, one child per
## `requires` id (an `unlocked` predicate for an entry, the inlined definition for a custom id).
func requirement_definition(entry: CatalogEntry) -> Dictionary:
	var children: Array = []
	for required in entry.requires:
		if requirements.has(required):
			children.append(requirements[required].duplicate(true))
		else:
			children.append({"type": "unlocked", "key": String(required)})
	return {"type": "all", "children": children}


## Defines every custom requirement and every entry (under its id) in `requirement_module` (a
## RequirementModule). An entry without `requires` gets an empty "all", which passes. Returns false
## (with a warning) when one is rejected; the others are still defined.
## The parameter is typed RefCounted on purpose, not RequirementModule: in a fresh project Godot can
## compile this addon script before the C# global classes are registered (#370, #371).
func register_requirements(requirement_module: RefCounted) -> bool:
	if requirement_module == null:
		push_warning("Catalog: register_requirements needs a RequirementModule.")
		return false
	var ok := true
	for id: StringName in requirements:
		if not requirement_module.define(String(id), requirements[id]):
			push_warning("Catalog: the requirement '%s' was rejected by the RequirementModule." % id)
			ok = false
	for entry in entries:
		if entry == null or entry.id.is_empty():
			continue
		if not requirement_module.define(String(entry.id), requirement_definition(entry)):
			push_warning("Catalog: the requirements of '%s' were rejected by the RequirementModule." % entry.id)
			ok = false
	return ok


func _entry_warnings(i: int) -> PackedStringArray:
	var warnings := PackedStringArray()
	var entry := entries[i]
	if entry == null:
		warnings.append("entry %d is empty" % i)
		return warnings
	if entry.id.is_empty():
		warnings.append("entry %d has no id" % i)
	else:
		var first := _first_index(entry.id)
		if first < i:
			warnings.append("duplicate id '%s' (entries %d and %d)" % [entry.id, first, i])
		elif requirements.has(entry.id):
			warnings.append("'%s' is both an entry and a custom requirement" % entry.id)
	for required in entry.requires:
		if not has_entry(required) and not requirements.has(required):
			warnings.append("'%s' requires unknown id '%s'" % [_name(entry, i), required])
	if (entry.kind == CatalogEntry.Kind.UNIT or entry.kind == CatalogEntry.Kind.BUILDING) and entry.scene == null:
		warnings.append("'%s' is a %s without a scene" % [_name(entry, i), "unit" if entry.kind == CatalogEntry.Kind.UNIT else "building"])
	return warnings


func _first_index(id: StringName) -> int:
	for i in entries.size():
		if entries[i] != null and entries[i].id == id:
			return i
	return -1


## One warning per cycle through entries' `requires`: "requires cycle: a -> b -> a".
func _cycle_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	for cycle in _cycles():
		warnings.append(_cycle_message(cycle))
	return warnings


## Every cycle through entries' `requires`, once each, as the ids along it (the first id repeated last).
func _cycles() -> Array[PackedStringArray]:
	var cycles: Array[PackedStringArray] = []
	var state := {}  # id -> 1 while on the path, 2 when done
	for entry in entries:
		if entry != null and not entry.id.is_empty() and not state.has(entry.id):
			_visit(entry.id, [], state, cycles)
	return cycles


func _visit(id: StringName, path: Array[StringName], state: Dictionary, cycles: Array[PackedStringArray]) -> void:
	state[id] = 1
	path.append(id)
	var entry := get_entry(id)
	for required in entry.requires:
		if not has_entry(required):
			continue
		if state.get(required, 0) == 1:
			var names := PackedStringArray()
			for step in path.slice(path.find(required)):
				names.append(String(step))
			names.append(String(required))
			cycles.append(names)
		elif not state.has(required):
			_visit(required, path, state, cycles)
	path.pop_back()
	state[id] = 2


static func _cycle_message(cycle: PackedStringArray) -> String:
	return "requires cycle: %s" % " -> ".join(cycle)


static func _name(entry: CatalogEntry, index: int) -> String:
	return String(entry.id) if not entry.id.is_empty() else "entry %d" % index
