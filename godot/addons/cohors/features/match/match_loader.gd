class_name MatchLoader
extends RefCounted
## Builds a running match from a MatchSetup (#417), always in this order:
##
## 0. check: the setup's validation (MatchSetup.get_warnings()), the services and targets below, and a
##    parent inside a tree that has an EntityRegistry. Nothing is built when a check fails.
## 1. instantiate the map under the parent and find each slot's start: the setup's map_definition slot
##    start_position (relative to the map root) when there is a definition, or else the StartPosition2D/3D
##    marker whose `slot` is the slot's start_index. A slot without a start fails the load here, naming
##    the slot, before any service changes;
## 2. create one team stock per slot (EconomyModule.create_team_stock, unlimited) and deposit its
##    starting resources;
## 3. grant each slot's faction doctrine to its team (TeamContextBridge.stage_grant under
##    DOCTRINE_GRANT_KEY), then commit the team context at tick 0 so the doctrines hold from the start;
## 4. spawn the starting units around the slot's start, under the map root, with their `team` set. The
##    layout depends only on the setup's seed, the team and the unit count (see spawn_offsets());
## 5. register each team (its alliance's condition, MatchSetup.condition_for) and each starting unit
##    (tags: the catalog entry id and the unit's groups) with MatchRulesBridge;
## 6. set the local team (the LOCAL slot's) on `selection.team`, `vision.observing_team` and each
##    `hud_nodes` entry's `local_team`. With no LOCAL slot they are left as they are.
##
## A failure after step 1 frees the map and reports why; services passed in keep what the earlier steps
## put in them, so give each load fresh ones. The services are optional: the loader creates an
## EconomyModule and a MatchRulesBridge when none is set. A TeamContextBridge cannot be made here (it needs
## the game's attributes): set a configured one when a slot has a faction.

## The grant key of a faction doctrine in the team context.
const DOCTRINE_GRANT_KEY := 1
## Loaded by path, not by class name: in a fresh project this script can compile before the C# global
## classes are registered (#370, #371).
const ECONOMY_SCRIPT := "res://addons/cohors/dotnet/Economy/EconomyModule.cs"
const RULES_SCRIPT := "res://addons/cohors/dotnet/Gameplay/MatchRulesBridge.cs"

## The EconomyModule for the team stocks. Null: the loader creates one.
var economy: RefCounted
## The MatchRulesBridge the match is registered with. Null: the loader creates one.
var rules: RefCounted
## A configured TeamContextBridge for the doctrines. Required when a slot has a faction.
var teams: RefCounted
## A SelectionManager (or any node with `team`) that selects for the local team. Optional.
var selection: Node
## A VisionManager (or any node with `observing_team`) that shows the local team's sight. Optional.
var vision: Node
## Nodes with a `local_team` property: the HUD, CombatFx2D/3D. Optional.
var hud_nodes: Array[Node] = []


## Builds the match of `setup` under `parent` (which must be inside a tree with an EntityRegistry).
func load_match(setup: MatchSetup, parent: Node) -> MatchLoadResult:
	var result := MatchLoadResult.new()
	result.errors = _check(setup, parent)
	if not result.is_ok():
		return result
	# 1. The map and each slot's start.
	var map := setup.map.instantiate()
	parent.add_child(map)
	result.map = map
	result.local_team = setup.get_local_team()
	var markers := {} if setup.map_definition != null else _find_starts(map, result.errors)
	for i in setup.slots.size():
		var slot := setup.slots[i]
		var start: Variant = _start_of(setup.map_definition, markers, slot.start_index, map)
		if start == null:
			var source := "its map definition has no slot %d" % slot.start_index if setup.map_definition != null else "the map has no StartPosition2D or StartPosition3D with slot %d" % slot.start_index
			result.errors.append("slot %d (team %d) has no start: %s" % [i, slot.team, source])
		else:
			result.starts[slot.team] = start
	if not result.is_ok():
		return _fail(result)
	result.economy = economy if economy != null else (load(ECONOMY_SCRIPT) as Script).new()
	result.rules = rules if rules != null else (load(RULES_SCRIPT) as Script).new()
	result.teams = teams
	# 2. Team stocks and starting resources.
	for i in setup.slots.size():
		var slot := setup.slots[i]
		var stock: int = result.economy.create_team_stock(slot.team, -1)
		if stock < 0:
			result.errors.append("slot %d (team %d): the economy already has a stock for the team" % [i, slot.team])
			return _fail(result)
		result.stocks[slot.team] = stock
		for type: String in slot.starting_resources:
			result.economy.deposit(stock, type, slot.starting_resources[type])
	# 3. Faction doctrines.
	var granted := false
	for slot in setup.slots:
		if slot.faction.is_empty():
			continue
		var doctrine: Dictionary = setup.factions[slot.faction]
		var modifiers: Array[Dictionary] = []
		modifiers.assign(doctrine.get("modifiers", []))
		var capabilities := PackedStringArray(doctrine.get("capabilities", []))
		result.teams.stage_grant(slot.team, DOCTRINE_GRANT_KEY, modifiers, capabilities)
		granted = true
	if granted:
		for r: Dictionary in result.teams.commit(0):
			if r["kind"] == "Grant" and r["error"] != "":
				result.errors.append("team %d doctrine refused: %s %s" % [r["team"], r["error"], r["detail"]])
		if not result.is_ok():
			return _fail(result)
	# 4. Starting units.
	for i in setup.slots.size():
		var slot := setup.slots[i]
		var spawned: Array[Node] = []
		result.units[slot.team] = spawned
		var offsets := spawn_offsets(setup, slot.team, slot.starting_units.size())
		for u in slot.starting_units.size():
			var unit := _spawn(slot.starting_units[u], slot.team, result.starts[slot.team], offsets[u], map, "slot %d (team %d)" % [i, slot.team], result.errors)
			if unit == null:
				return _fail(result)
			spawned.append(unit)
	# 5. Teams and starting units in the match rules.
	for i in setup.slots.size():
		var slot := setup.slots[i]
		if not result.rules.add_team(slot.team, slot.alliance, setup.condition_for(slot.alliance)):
			result.errors.append("slot %d (team %d): the match rules refused the team" % [i, slot.team])
			return _fail(result)
	for i in setup.slots.size():
		var slot := setup.slots[i]
		var spawned: Array = result.units[slot.team]
		for u in spawned.size():
			var unit: Node = spawned[u]
			if not result.rules.add_entity(unit.get(&"entity_id"), slot.team, _tags(slot.starting_units[u], unit)):
				result.errors.append("slot %d (team %d): the match rules refused unit '%s'" % [i, slot.team, slot.starting_units[u].id])
				return _fail(result)
	# 6. The local team.
	if result.local_team >= 0:
		if selection != null:
			selection.set(&"team", result.local_team)
		if vision != null:
			vision.set(&"observing_team", result.local_team)
		for node in hud_nodes:
			node.set(&"local_team", result.local_team)
	return result


## Where `count` starting units of `team` go, relative to their start: the start itself for one
## unit, otherwise evenly around a circle of setup.spawn_radius whose first angle comes from a generator
## seeded with the setup's seed and the team. The same inputs always give the same offsets.
static func spawn_offsets(setup: MatchSetup, team: int, count: int) -> Array[Vector2]:
	var offsets: Array[Vector2] = []
	if count == 1:
		offsets.append(Vector2.ZERO)
		return offsets
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([setup.seed, team])
	var first := rng.randf() * TAU
	for k in count:
		offsets.append(Vector2.from_angle(first + TAU * k / count) * setup.spawn_radius)
	return offsets


func _check(setup: MatchSetup, parent: Node) -> PackedStringArray:
	var errors := PackedStringArray()
	if setup == null:
		errors.append("no match setup")
		return errors
	errors.append_array(setup.get_warnings())
	if parent == null or not parent.is_inside_tree():
		errors.append("the parent of the map must be inside the scene tree")
	elif parent.get_tree().get_first_node_in_group(EntityRegistry.GROUP) == null:
		errors.append("the scene tree has no EntityRegistry: starting units would have no EntityId")
	for i in setup.slots.size():
		var slot := setup.slots[i]
		if slot == null or slot.faction.is_empty():
			continue
		if teams == null or not teams.call(&"is_configured"):
			errors.append("slot %d (team %d) has faction '%s', but the loader has no configured TeamContextBridge" % [i, slot.team, slot.faction])
	if selection != null and not &"team" in selection:
		errors.append("selection has no `team` property")
	if vision != null and not &"observing_team" in vision:
		errors.append("vision has no `observing_team` property")
	for node in hud_nodes:
		if node == null or not &"local_team" in node:
			errors.append("a hud node has no `local_team` property")
	return errors


## Marker slot to marker, over the whole map in tree order. A repeated slot is an error.
static func _find_starts(map: Node, errors: PackedStringArray) -> Dictionary:
	var markers := {}
	var pending: Array[Node] = [map]
	while not pending.is_empty():
		var node: Node = pending.pop_front()
		if node is StartPosition2D or node is StartPosition3D:
			var slot: int = node.slot
			if markers.has(slot):
				errors.append("the map has two start markers for slot %d (%s and %s)" % [slot, markers[slot].name, node.name])
			else:
				markers[slot] = node
		pending.append_array(node.get_children())
	return markers


## The world position of start `index`: a Vector2 in 2D, a Vector3 in 3D, or null when there is none.
## A definition's start_position is on the map root's plane ((x, y), or (x, z) in a Node3D root).
static func _start_of(definition: MapDefinition, markers: Dictionary, index: int, map: Node) -> Variant:
	if definition != null:
		if index < 0 or index >= definition.slots.size() or definition.slots[index] == null:
			return null
		var plane := definition.slots[index].start_position
		if map is Node3D:
			return (map as Node3D).global_transform * Vector3(plane.x, 0.0, plane.y)
		return (map as Node2D).global_transform * plane if map is Node2D else plane
	var marker: Node = markers.get(index)
	if marker == null:
		return null
	return marker.global_position


## Instantiates `entry` for `team` at the world point `start` plus `offset` (on x, z in 3D), as a child
## of `map`.
static func _spawn(entry: CatalogEntry, team: int, start: Variant, offset: Vector2, map: Node, label: String, errors: PackedStringArray) -> Node:
	var unit := entry.scene.instantiate()
	if start is Vector2:
		if not unit is Node2D:
			errors.append("%s starting unit '%s' is not a Node2D, but its start is on a 2D map" % [label, entry.id])
			unit.free()
			return null
		var point: Vector2 = start + offset
		unit.position = (map as Node2D).global_transform.affine_inverse() * point if map is Node2D else point
	else:
		if not unit is Node3D:
			errors.append("%s starting unit '%s' is not a Node3D, but its start is on a 3D map" % [label, entry.id])
			unit.free()
			return null
		var point: Vector3 = start + Vector3(offset.x, 0.0, offset.y)
		unit.position = (map as Node3D).global_transform.affine_inverse() * point if map is Node3D else point
	if &"team" in unit:
		unit.set(&"team", team)
	map.add_child(unit)
	var id = unit.get(&"entity_id")
	if not id is int or not EntityId.is_valid(id):
		errors.append("%s starting unit '%s' has no EntityId (its scene root needs an entity script)" % [label, entry.id])
		return null
	return unit


## The entry id, then the unit's groups (Godot-internal groups, starting with "_", left out).
static func _tags(entry: CatalogEntry, unit: Node) -> PackedStringArray:
	var tags := PackedStringArray([String(entry.id)])
	for group in unit.get_groups():
		if not String(group).begins_with("_") and not tags.has(String(group)):
			tags.append(String(group))
	return tags


## Frees the map of a failed load (its units with it).
static func _fail(result: MatchLoadResult) -> MatchLoadResult:
	if result.map != null:
		result.map.get_parent().remove_child(result.map)
		result.map.free()
		result.map = null
	result.units.clear()
	result.starts.clear()
	return result
