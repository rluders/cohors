@tool
@icon("res://addons/cohors/icons/catalog.svg")
class_name Catalog
extends Resource
## What a game can make and do (#405): an ordered list of CatalogEntry records, looked up by id and by
## producer kind. One Catalog is the data the runtime (ProductionComponent.request_entry, the
## RequirementModule) and the editor read, so both agree.
##
## Validation (get_warnings(), reported by CohorsValidation): null entries, empty and duplicate ids,
## `requires` naming neither an entry nor a custom requirement, cycles through `requires`, a unit
## or building without a scene, and two entries of one producer kind (so on one command card, #415) with
## the same hotkey or the same card cell. Lookups return the first entry with an id.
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
	var index_of := _index_of()
	for i in entries.size():
		warnings.append_array(_entry_warnings(i, index_of))
	warnings.append_array(_cycle_warnings())
	return warnings


## The problems get_warnings() reports for entries[index]: its own (empty, no id, duplicate id, unknown
## `requires`, no scene) and the cycles through it. The editor data table (#411) shows them on the
## entry's row. For every entry at once, use get_all_entry_warnings().
func get_entry_warnings(index: int) -> PackedStringArray:
	if index < 0 or index >= entries.size():
		return PackedStringArray()
	return get_all_entry_warnings()[index]


## get_entry_warnings() of every entry, in entry order, from one pass over the catalog. An entry on a
## cycle gets every cycle get_warnings() reports through it; an entry that is on a cycle none of those
## reported messages passes through (the walk reports one back edge per cycle) gets the shortest cycle
## through it, in the same "requires cycle: a -> b -> a" form.
func get_all_entry_warnings() -> Array[PackedStringArray]:
	var index_of := _index_of()
	var cycles := _cycles(index_of)
	var on_cycle := _on_cycle(index_of)
	var all: Array[PackedStringArray] = []
	for i in entries.size():
		var warnings := _entry_warnings(i, index_of)
		var entry := entries[i]
		if entry != null and not entry.id.is_empty() and index_of.get(entry.id, -1) == i and on_cycle.has(entry.id):
			var found := false
			for cycle in cycles:
				if String(entry.id) in cycle:
					warnings.append(_cycle_message(cycle))
					found = true
			if not found:
				warnings.append(_cycle_message(_shortest_cycle(entry.id, index_of)))
		all.append(warnings)
	return all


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


func _entry_warnings(i: int, index_of: Dictionary) -> PackedStringArray:
	var warnings := PackedStringArray()
	var entry := entries[i]
	if entry == null:
		warnings.append("entry %d is empty" % i)
		return warnings
	if entry.id.is_empty():
		warnings.append("entry %d has no id" % i)
	else:
		var first: int = index_of[entry.id]
		if first < i:
			warnings.append("duplicate id '%s' (entries %d and %d)" % [entry.id, first, i])
		elif requirements.has(entry.id):
			warnings.append("'%s' is both an entry and a custom requirement" % entry.id)
	warnings.append_array(_card_warnings(i))
	for required in entry.requires:
		# An empty id is never indexed, but has_entry(&"") is true when an entry has no id: keep that.
		if not index_of.has(required) and not requirements.has(required) and not (required.is_empty() and has_entry(required)):
			warnings.append("'%s' requires unknown id '%s'" % [_name(entry, i), required])
	if (entry.kind == CatalogEntry.Kind.UNIT or entry.kind == CatalogEntry.Kind.BUILDING) and entry.scene == null:
		warnings.append("'%s' is a %s without a scene" % [_name(entry, i), "unit" if entry.kind == CatalogEntry.Kind.UNIT else "building"])
	return warnings


## A command card shows every entry of a producer kind at once (#415): an entry whose hotkey or card cell an
## earlier entry of one of its producer kinds already uses is reported, once per kind and clash.
func _card_warnings(i: int) -> PackedStringArray:
	var warnings := PackedStringArray()
	var entry := entries[i]
	for kind in entry.producer_kinds:
		for j in i:
			var other := entries[j]
			if other == null or not other.is_made_by(kind):
				continue
			if entry.hotkey != KEY_NONE and other.hotkey == entry.hotkey:
				warnings.append("'%s' and '%s' both use the hotkey %s on the '%s' command card" % [_name(other, j), _name(entry, i), OS.get_keycode_string(entry.hotkey), kind])
			if entry.card_cell.x >= 0 and entry.card_cell.y >= 0 and other.card_cell == entry.card_cell:
				warnings.append("'%s' and '%s' both take the cell %s of the '%s' command card" % [_name(other, j), _name(entry, i), entry.card_cell, kind])
	return warnings


## Entry id -> the index of the first entry with it (the one lookups return).
func _index_of() -> Dictionary:
	var index_of := {}
	for i in entries.size():
		var entry := entries[i]
		if entry != null and not entry.id.is_empty() and not index_of.has(entry.id):
			index_of[entry.id] = i
	return index_of


## One warning per cycle through entries' `requires`: "requires cycle: a -> b -> a".
func _cycle_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	for cycle in _cycles(_index_of()):
		warnings.append(_cycle_message(cycle))
	return warnings


## The cycles a depth-first walk over entries' `requires` finds, one per back edge, as the ids along it
## (the first id repeated last).
func _cycles(index_of: Dictionary) -> Array[PackedStringArray]:
	var cycles: Array[PackedStringArray] = []
	var state := {}  # id -> 1 while on the path, 2 when done
	for entry in entries:
		if entry != null and not entry.id.is_empty() and not state.has(entry.id):
			_visit(entry.id, [], state, cycles, index_of)
	return cycles


func _visit(id: StringName, path: Array[StringName], state: Dictionary, cycles: Array[PackedStringArray], index_of: Dictionary) -> void:
	state[id] = 1
	path.append(id)
	for required in entries[index_of[id]].requires:
		if not index_of.has(required):
			continue
		if state.get(required, 0) == 1:
			var names := PackedStringArray()
			for step in path.slice(path.find(required)):
				names.append(String(step))
			names.append(String(required))
			cycles.append(names)
		elif not state.has(required):
			_visit(required, path, state, cycles, index_of)
	path.pop_back()
	state[id] = 2


## The ids that lie on some cycle through `requires`: members of a strongly connected component with
## more than one id, or an id that requires itself (Tarjan, one pass).
func _on_cycle(index_of: Dictionary) -> Dictionary:
	var walk := {"next": 0, "index": {}, "low": {}, "stack": [], "on_stack": {}, "found": {}}
	for id: StringName in index_of:
		if not walk["index"].has(id):
			_strong_connect(id, walk, index_of)
	return walk["found"]


func _strong_connect(id: StringName, walk: Dictionary, index_of: Dictionary) -> void:
	walk["index"][id] = walk["next"]
	walk["low"][id] = walk["next"]
	walk["next"] += 1
	walk["stack"].append(id)
	walk["on_stack"][id] = true
	for required in entries[index_of[id]].requires:
		if not index_of.has(required):
			continue
		if required == id:
			walk["found"][id] = true
		elif not walk["index"].has(required):
			_strong_connect(required, walk, index_of)
			walk["low"][id] = mini(walk["low"][id], walk["low"][required])
		elif walk["on_stack"].has(required):
			walk["low"][id] = mini(walk["low"][id], walk["index"][required])
	if walk["low"][id] == walk["index"][id]:
		var component: Array[StringName] = []
		while true:
			var member: StringName = walk["stack"].pop_back()
			walk["on_stack"].erase(member)
			component.append(member)
			if member == id:
				break
		if component.size() > 1:
			for member in component:
				walk["found"][member] = true


## The shortest cycle from `id` back to itself through `requires` (breadth first), as ids.
func _shortest_cycle(id: StringName, index_of: Dictionary) -> PackedStringArray:
	var came_from := {}
	var queue: Array[StringName] = [id]
	while not queue.is_empty():
		var current: StringName = queue.pop_front()
		for required in entries[index_of[current]].requires:
			if not index_of.has(required):
				continue
			if required == id:
				var names := PackedStringArray([String(id)])
				var step := current
				var back := PackedStringArray()
				while step != id:
					back.append(String(step))
					step = came_from[step]
				back.reverse()
				names.append_array(back)
				names.append(String(id))
				return names
			if not came_from.has(required) and required != id:
				came_from[required] = current
				queue.append(required)
	return PackedStringArray([String(id), String(id)])


static func _cycle_message(cycle: PackedStringArray) -> String:
	return "requires cycle: %s" % " -> ".join(cycle)


static func _name(entry: CatalogEntry, index: int) -> String:
	return String(entry.id) if not entry.id.is_empty() else "entry %d" % index
