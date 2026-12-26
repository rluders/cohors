@tool
@icon("res://addons/cohors/icons/match_setup.svg")
class_name MatchSetup
extends Resource
## The choices a match starts from (#417): the map, the player slots, the factions, the victory rules
## and the seed. MatchLoader builds the world from it; MatchSession follows it to the end.
##
## Validation (get_warnings(), reported by CohorsValidation): a map, at least one slot, unique teams, at
## most one LOCAL slot and no AI slot (reserved), starts the map has (a map_definition slot, or else a
## StartPosition2D/3D marker of the map scene) that no other slot uses, known factions, starting units that
## are units or buildings with a scene, and rules in the MatchRulesBridge.add_team shape. Reading the map's
## markers does not instantiate it.

## The condition of an alliance that `rules` does not list: defeated when every registered entity is
## destroyed.
const DEFAULT_CONDITION := {"type": "elimination"}

## The map scene. Without a map_definition, its StartPosition2D / StartPosition3D markers (their `slot`)
## are the starts slots name.
@export var map: PackedScene
## Optional (#404): the map's description. When set, its slots' start positions (relative to the map
## root) are the starts, and the scene's markers are not read.
@export var map_definition: MapDefinition
## The players, in order. Each has its own team.
@export var slots: Array[PlayerSlot] = []
## Faction id to the doctrine granted to its teams (TeamContextBridge.stage_grant): a Dictionary with
## `modifiers` (Array of modifier Dictionaries) and `capabilities` (capability ids), both optional, e.g.
## {&"iron": {"modifiers": [{"attribute": 0, "op": 1, "value": 1.5}], "capabilities": ["strategic.barrage"]}}.
@export var factions: Dictionary[StringName, Dictionary] = {}
## Alliance to its defeat condition, in the shape MatchRulesBridge.add_team takes:
## {"type": "elimination"} or {"type": "key_entity", "tag": "hq"}. Unlisted alliances use DEFAULT_CONDITION.
@export var rules: Dictionary[int, Dictionary] = {}
## Seeds the spawn layout: the same setup and seed spawn every unit at the same place.
@export var seed := 0
## World units between a start and the starting units placed around it (pixels in 2D).
@export_range(0.0, 1000.0, 0.1, "or_greater") var spawn_radius := 2.0


## The defeat condition of `alliance`: its `rules` entry or DEFAULT_CONDITION.
func condition_for(alliance: int) -> Dictionary:
	return rules.get(alliance, DEFAULT_CONDITION).duplicate(true)


## The first LOCAL slot's team, or -1 when no slot is LOCAL.
func get_local_team() -> int:
	for slot in slots:
		if slot != null and slot.controller == PlayerSlot.Controller.LOCAL:
			return slot.team
	return -1


## The start indices the map offers, sorted: the map_definition's slot indices when it is set, else the
## `slot` of each StartPosition2D / StartPosition3D marker in the map scene, read from the scene data
## (instanced sub-scenes and inherited scenes included) as MapDefinition reads it. Empty without either.
func get_map_start_indices() -> PackedInt32Array:
	var indices := PackedInt32Array()
	if map_definition != null:
		for i in map_definition.slots.size():
			if map_definition.slots[i] != null:
				indices.append(i)
		return indices
	if map != null:
		var nodes: Dictionary[String, Dictionary] = {}
		MapDefinition._collect_markers(map.get_state(), ".", nodes, 0)
		for path in nodes:
			if nodes[path]["start"]:
				indices.append(nodes[path]["slot"])
	indices.sort()
	return indices


## Every problem of the setup, in slot order. Empty when it is valid.
func get_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if map == null:
		warnings.append("no map scene")
	if slots.is_empty():
		warnings.append("no player slots")
	var starts := get_map_start_indices()
	var teams := {}
	var used_starts := {}
	var locals := 0
	for i in slots.size():
		var slot := slots[i]
		if slot == null:
			warnings.append("slot %d is empty" % i)
			continue
		var name := "slot %d (team %d)" % [i, slot.team]
		if slot.team < 0:
			warnings.append("%s has a negative team" % name)
		elif teams.has(slot.team):
			warnings.append("%s repeats the team of slot %d" % [name, teams[slot.team]])
		else:
			teams[slot.team] = i
		if slot.alliance < 0:
			warnings.append("%s has a negative alliance" % name)
		if slot.controller == PlayerSlot.Controller.AI:
			warnings.append("%s uses the ai controller, which is not supported yet" % name)
		elif slot.controller == PlayerSlot.Controller.LOCAL:
			locals += 1
			if locals == 2:
				warnings.append("%s is a second local slot" % name)
		if (map != null or map_definition != null) and not starts.has(slot.start_index):
			warnings.append("%s starts at index %d, but the map has no start with that index (starts: %s)" % [name, slot.start_index, Array(starts)])
		elif used_starts.has(slot.start_index):
			warnings.append("%s shares start %d with slot %d" % [name, slot.start_index, used_starts[slot.start_index]])
		else:
			used_starts[slot.start_index] = i
		if not slot.faction.is_empty() and not factions.has(slot.faction):
			warnings.append("%s has unknown faction '%s'" % [name, slot.faction])
		for type: String in slot.starting_resources:
			if type.is_empty():
				warnings.append("%s has a starting resource without a type" % name)
			elif slot.starting_resources[type] < 0:
				warnings.append("%s starts with a negative amount of '%s'" % [name, type])
		for u in slot.starting_units.size():
			var entry := slot.starting_units[u]
			if entry == null:
				warnings.append("%s starting unit %d is empty" % [name, u])
			elif entry.kind != CatalogEntry.Kind.UNIT and entry.kind != CatalogEntry.Kind.BUILDING:
				warnings.append("%s starting unit '%s' is not a unit or building" % [name, entry.id])
			elif entry.scene == null:
				warnings.append("%s starting unit '%s' has no scene" % [name, entry.id])
	for faction: StringName in factions:
		warnings.append_array(_faction_warnings(faction, factions[faction]))
	for alliance: int in rules:
		var problem := _condition_problem(rules[alliance])
		if not problem.is_empty():
			warnings.append("rule of alliance %d %s" % [alliance, problem])
	return warnings


static func _faction_warnings(faction: StringName, doctrine: Dictionary) -> PackedStringArray:
	var warnings := PackedStringArray()
	var modifiers = doctrine.get("modifiers", [])
	if not modifiers is Array or (modifiers as Array).any(func(m) -> bool: return not m is Dictionary):
		warnings.append("faction '%s' modifiers must be an Array of Dictionaries" % faction)
	var capabilities = doctrine.get("capabilities", [])
	if not (capabilities is Array or capabilities is PackedStringArray):
		warnings.append("faction '%s' capabilities must be an Array of ids" % faction)
	return warnings


## "" when `condition` is one MatchRulesBridge.add_team accepts, else what is wrong with it.
static func _condition_problem(condition: Dictionary) -> String:
	var type = condition.get("type")
	if not (type is String or type is StringName):
		return "has no type"
	match String(type):
		"elimination":
			return ""
		"key_entity":
			var tag = condition.get("tag")
			if not (tag is String or tag is StringName) or String(tag).is_empty():
				return "is key_entity without a tag"
			return ""
	return "has unknown type '%s'" % type
