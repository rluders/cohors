extends GdUnitTestSuite
## #417: MatchSetup (and its validation through CohorsValidation), MatchLoader's six steps on a 1v1 test
## map, the seeded spawn layout, and MatchSession's match_ended.

const MAP_2D := "res://tests/fixtures/match/match_map_2d.tscn"
const MAP_3D := "res://tests/fixtures/match/match_map_3d.tscn"
const MAP_NESTED := "res://tests/fixtures/match/match_map_nested_2d.tscn"
const WORKER_2D := "res://tests/fixtures/match/match_unit_2d.tscn"
const HQ_2D := "res://tests/fixtures/match/match_hq_2d.tscn"
const SCOUT_3D := "res://tests/fixtures/match/match_unit_3d.tscn"
const BLUE := 0
const RED := 1
const BUILD_SPEED := 0
## The map root sits at (100, 50) and its Starts node at (10, 0): start 0 at (110, 50), start 1 at (510, 350).
const START_0 := Vector2(110, 50)
const START_1 := Vector2(510, 350)


## Stands in for SelectionManager (team), VisionManager (observing_team) and a HUD (local_team).
class LocalTeamProbe extends Node:
	var team := -1
	var observing_team := -1
	var local_team := -1


var _teams: TeamContextBridge


func _entry(id: StringName, path: String, kind := CatalogEntry.Kind.UNIT) -> CatalogEntry:
	var entry := CatalogEntry.new()
	entry.id = id
	entry.kind = kind
	entry.scene = load(path) if not path.is_empty() else null
	return entry


func _slot(team: int, alliance: int, start: int, controller := PlayerSlot.Controller.NONE) -> PlayerSlot:
	var slot := PlayerSlot.new()
	slot.team = team
	slot.alliance = alliance
	slot.start_index = start
	slot.controller = controller
	return slot


## Blue (local, "iron" doctrine, 200 gold, an HQ and two workers) against red (no doctrine, 50 gold and
## 10 wood, an HQ and a worker), key-entity rules on "hq".
func _setup_1v1(seed_value := 42) -> MatchSetup:
	var setup := MatchSetup.new()
	setup.map = load(MAP_2D)
	setup.seed = seed_value
	setup.spawn_radius = 32.0
	var blue := _slot(BLUE, 0, 0, PlayerSlot.Controller.LOCAL)
	blue.faction = &"iron"
	blue.color = Color.BLUE
	blue.starting_resources = {"gold": 200}
	blue.starting_units = [_entry(&"hq", HQ_2D, CatalogEntry.Kind.BUILDING), _entry(&"worker", WORKER_2D), _entry(&"worker", WORKER_2D)]
	var red := _slot(RED, 1, 1)
	red.color = Color.RED
	red.starting_resources = {"gold": 50, "wood": 10}
	red.starting_units = [_entry(&"hq", HQ_2D, CatalogEntry.Kind.BUILDING), _entry(&"worker", WORKER_2D)]
	setup.slots = [blue, red]
	setup.factions = {&"iron": {"modifiers": [{"attribute": BUILD_SPEED, "op": 1, "value": 1.5}], "capabilities": ["strategic.barrage"]}}
	setup.rules = {0: {"type": "key_entity", "tag": "hq"}, 1: {"type": "key_entity", "tag": "hq"}}
	return setup


func _configured_teams() -> TeamContextBridge:
	var attributes := AttributeBridge.new()
	assert_str(attributes.configure([
		{"id": BUILD_SPEED, "key": "build_speed", "unit": "x", "default": 1.0, "min": 0.0, "max": 10.0},
	])).is_empty()
	var teams := TeamContextBridge.new()
	assert_str(teams.configure(attributes, null)).is_empty()
	return teams


## A world with an EntityRegistry, in the tree.
func _world() -> Node:
	var world: Node = auto_free(Node2D.new())
	world.add_child(EntityRegistry.new())
	add_child(world)
	return world


func _loader() -> MatchLoader:
	var loader := MatchLoader.new()
	_teams = _configured_teams()
	loader.teams = _teams
	return loader


func _positions(units: Array) -> Array:
	return units.map(func(unit: Node) -> Vector2: return (unit as Node2D).global_position)


func _has(messages: PackedStringArray, fragment: String) -> bool:
	return Array(messages).any(func(m: String) -> bool: return m.contains(fragment))


# --- MatchLoader: a 1v1 on the test map ---

func test_loads_a_1v1_setup_step_by_step() -> void:
	var setup := _setup_1v1()
	assert_array(Array(setup.get_warnings())).is_empty()
	var world := _world()
	var loader := _loader()
	var selection: LocalTeamProbe = auto_free(LocalTeamProbe.new())
	var vision: LocalTeamProbe = auto_free(LocalTeamProbe.new())
	var hud: LocalTeamProbe = auto_free(LocalTeamProbe.new())
	loader.selection = selection
	loader.vision = vision
	loader.hud_nodes = [hud]
	var result := loader.load_match(setup, world)
	assert_array(Array(result.errors)).is_empty()
	assert_bool(result.is_ok()).is_true()
	# 1. The map is under the parent and each slot has its start.
	assert_object(result.map).is_not_null()
	assert_object(result.map.get_parent()).is_same(world)
	assert_str(result.map.name).is_equal("MatchMap2D")
	assert_vector(result.starts[BLUE]).is_equal_approx(START_0, Vector2.ONE * 0.001)
	assert_vector(result.starts[RED]).is_equal_approx(START_1, Vector2.ONE * 0.001)
	# 2. One team stock per slot with its starting resources.
	var economy := result.economy
	assert_int(result.stocks[BLUE]).is_equal(economy.stock_of_team(BLUE))
	assert_int(result.stocks[RED]).is_equal(economy.stock_of_team(RED))
	assert_int(result.stocks[BLUE]).is_not_equal(result.stocks[RED])
	assert_int(economy.stock_amount(result.stocks[BLUE], "gold")).is_equal(200)
	assert_int(economy.stock_amount(result.stocks[RED], "gold")).is_equal(50)
	assert_int(economy.stock_amount(result.stocks[RED], "wood")).is_equal(10)
	# 3. The doctrine holds from the start, for blue only.
	assert_object(result.teams).is_same(_teams)
	assert_bool(_teams.has_capability(BLUE, "strategic.barrage")).is_true()
	assert_bool(_teams.has_capability(RED, "strategic.barrage")).is_false()
	assert_array(Array(_teams.evaluate_teams(PackedInt32Array([BLUE, RED]), BUILD_SPEED))).contains_exactly([1.5, 1.0])
	# 4. Starting units at their start, with their team and an EntityId.
	assert_int(result.units[BLUE].size()).is_equal(3)
	assert_int(result.units[RED].size()).is_equal(2)
	for team: int in [BLUE, RED]:
		var start: Vector2 = START_0 if team == BLUE else START_1
		for unit: Node2D in result.units[team]:
			assert_object(unit.get_parent()).is_same(result.map)
			assert_int(unit.team).is_equal(team)
			assert_bool(EntityId.is_valid(unit.entity_id)).is_true()
			assert_float(unit.global_position.distance_to(start)).is_equal_approx(32.0, 0.001)
	assert_str(result.units[BLUE][0].name).is_equal("HQ")
	# 5. Teams and starting units in the match rules.
	var rules := result.rules
	assert_int(rules.get_alliance(BLUE)).is_equal(0)
	assert_int(rules.get_alliance(RED)).is_equal(1)
	assert_int(rules.get_alive(BLUE)).is_equal(3)
	assert_int(rules.get_alive(RED)).is_equal(2)
	assert_int(rules.get_alive_tagged(BLUE, "hq")).is_equal(1)
	assert_int(rules.get_alive_tagged(BLUE, "worker")).is_equal(2)
	assert_bool(rules.is_ended()).is_false()
	# 6. The local team.
	assert_int(result.local_team).is_equal(BLUE)
	assert_int(selection.team).is_equal(BLUE)
	assert_int(vision.observing_team).is_equal(BLUE)
	assert_int(hud.local_team).is_equal(BLUE)


func test_a_single_starting_unit_stands_on_its_start() -> void:
	var setup := _setup_1v1()
	setup.slots[1].starting_units = [_entry(&"hq", HQ_2D, CatalogEntry.Kind.BUILDING)]
	var result := _loader().load_match(setup, _world())
	assert_bool(result.is_ok()).is_true()
	assert_vector((result.units[RED][0] as Node2D).global_position).is_equal_approx(START_1, Vector2.ONE * 0.001)


func test_services_passed_in_are_used() -> void:
	var loader := _loader()
	var economy := EconomyModule.new()
	var rules := MatchRulesBridge.new()
	loader.economy = economy
	loader.rules = rules
	var result := loader.load_match(_setup_1v1(), _world())
	assert_bool(result.is_ok()).is_true()
	assert_object(result.economy).is_same(economy)
	assert_object(result.rules).is_same(rules)
	assert_int(rules.get_alive(RED)).is_equal(2)


func test_no_local_slot_leaves_the_local_team_targets_alone() -> void:
	var setup := _setup_1v1()
	setup.slots[0].controller = PlayerSlot.Controller.NONE
	var loader := _loader()
	var selection: LocalTeamProbe = auto_free(LocalTeamProbe.new())
	selection.team = 3
	loader.selection = selection
	var result := loader.load_match(setup, _world())
	assert_bool(result.is_ok()).is_true()
	assert_int(result.local_team).is_equal(-1)
	assert_int(selection.team).is_equal(3)


func test_loads_units_around_3d_starts_on_the_ground_plane() -> void:
	var setup := MatchSetup.new()
	setup.map = load(MAP_3D)
	setup.spawn_radius = 3.0
	var a := _slot(BLUE, 0, 0, PlayerSlot.Controller.LOCAL)
	a.starting_units = [_entry(&"scout", SCOUT_3D), _entry(&"scout", SCOUT_3D)]
	var b := _slot(RED, 1, 1)
	b.starting_units = [_entry(&"scout", SCOUT_3D)]
	setup.slots = [a, b]
	assert_array(Array(setup.get_warnings())).is_empty()
	var world: Node = auto_free(Node3D.new())
	world.add_child(EntityRegistry.new())
	add_child(world)
	var result := MatchLoader.new().load_match(setup, world)
	assert_array(Array(result.errors)).is_empty()
	# The map root is at x = 5: start 0 at (5, 0, -10), start 1 at (5, 0, 10).
	for unit: Node3D in result.units[BLUE]:
		assert_float(unit.global_position.y).is_equal(0.0)
		assert_float(Vector2(unit.global_position.x - 5.0, unit.global_position.z + 10.0).length()).is_equal_approx(3.0, 0.001)
	assert_vector((result.units[RED][0] as Node3D).global_position).is_equal_approx(Vector3(5, 0, 10), Vector3.ONE * 0.001)
	assert_int(result.units[RED][0].team).is_equal(RED)
	assert_int(result.rules.get_alive(BLUE)).is_equal(2)


# --- the seeded spawn ---

## The spawned positions of each team after loading `setup` in a world of its own, freed afterwards.
func _spawn_positions(setup: MatchSetup) -> Dictionary:
	var world := _world()
	var result := _loader().load_match(setup, world)
	assert_array(Array(result.errors)).is_empty()
	var positions := {}
	for team: int in result.units:
		positions[team] = _positions(result.units[team])
	world.free()
	return positions


func test_the_same_seed_gives_the_same_spawn() -> void:
	var first := _spawn_positions(_setup_1v1(7))
	var second := _spawn_positions(_setup_1v1(7))
	assert_dict(second).is_equal(first)
	var other := _spawn_positions(_setup_1v1(8))
	assert_array(other[BLUE]).is_not_equal(first[BLUE])
	assert_array(other[RED]).is_not_equal(first[RED])


func test_spawn_offsets_are_spread_evenly_and_depend_only_on_their_inputs() -> void:
	var setup := _setup_1v1(3)
	var offsets := MatchLoader.spawn_offsets(setup, BLUE, 4)
	assert_array(offsets).is_equal(MatchLoader.spawn_offsets(setup, BLUE, 4))
	assert_array(offsets).is_not_equal(MatchLoader.spawn_offsets(setup, RED, 4))
	for k in 4:
		assert_float(offsets[k].length()).is_equal_approx(32.0, 0.001)
		assert_float(offsets[k].distance_to(offsets[(k + 1) % 4])).is_equal_approx(32.0 * sqrt(2.0), 0.001)
	assert_array(MatchLoader.spawn_offsets(setup, BLUE, 1)).is_equal([Vector2.ZERO])
	assert_array(MatchLoader.spawn_offsets(setup, BLUE, 0)).is_empty()


# --- failed loads ---

func test_an_invalid_setup_builds_nothing() -> void:
	var setup := _setup_1v1()
	setup.slots[1].team = BLUE
	var world := _world()
	var result := _loader().load_match(setup, world)
	assert_bool(result.is_ok()).is_false()
	assert_bool(_has(result.errors, "slot 1 (team 0) repeats the team of slot 0")).is_true()
	assert_object(result.map).is_null()
	assert_int(world.get_child_count()).is_equal(1)


func test_a_load_needs_a_registry_and_a_team_context_for_factions() -> void:
	var world: Node = auto_free(Node2D.new())
	add_child(world)
	var result := MatchLoader.new().load_match(_setup_1v1(), world)
	assert_bool(_has(result.errors, "no EntityRegistry")).is_true()
	assert_bool(_has(result.errors, "slot 0 (team 0) has faction 'iron', but the loader has no configured TeamContextBridge")).is_true()
	assert_int(world.get_child_count()).is_equal(0)


func test_a_start_the_map_repeats_fails_the_load_and_frees_the_map() -> void:
	var root := Node2D.new()
	for i in 2:
		var marker := StartPosition2D.new()
		marker.name = "Start%d" % i
		marker.slot = 0
		root.add_child(marker)
		marker.owner = root
	var map := PackedScene.new()
	assert_int(map.pack(root)).is_equal(OK)
	root.free()
	var setup := _setup_1v1()
	setup.map = map
	setup.slots = [setup.slots[1]]
	setup.slots[0].start_index = 0
	assert_array(Array(setup.get_warnings())).is_empty()
	var world := _world()
	var economy := EconomyModule.new()
	var loader := _loader()
	loader.economy = economy
	var result := loader.load_match(setup, world)
	assert_bool(_has(result.errors, "the map has two start markers for slot 0 (Start0 and Start1)")).is_true()
	assert_object(result.map).is_null()
	assert_int(world.get_child_count()).is_equal(1)
	assert_int(economy.stock_of_team(RED)).is_equal(-1)


func test_a_refused_team_fails_the_load_and_frees_the_map() -> void:
	var rules := MatchRulesBridge.new()
	assert_bool(rules.add_team(RED, 1, {"type": "elimination"})).is_true()
	var loader := _loader()
	loader.rules = rules
	var world := _world()
	var result := loader.load_match(_setup_1v1(), world)
	assert_bool(_has(result.errors, "slot 1 (team 1): the match rules refused the team")).is_true()
	assert_object(result.map).is_null()
	assert_bool(result.units.is_empty()).is_true()
	assert_int(world.get_child_count()).is_equal(1)


# --- MatchSetup validation ---

func test_a_valid_setup_has_no_problems_in_cohors_validation() -> void:
	assert_array(CohorsValidation.validate_resource(_setup_1v1())).is_empty()


func test_validation_reports_each_rule() -> void:
	var setup := _setup_1v1()
	var third := _slot(BLUE, 2, 9, PlayerSlot.Controller.LOCAL)
	third.faction = &"bronze"
	third.starting_units = [_entry(&"ghost", ""), _entry(&"armor", WORKER_2D, CatalogEntry.Kind.UPGRADE), null]
	third.starting_resources = {"gold": -5}
	var fourth := _slot(4, 3, 1, PlayerSlot.Controller.AI)
	setup.slots = [setup.slots[0], setup.slots[1], third, fourth, null]
	setup.rules[2] = {"type": "key_entity"}
	setup.rules[3] = {"type": "conquest"}
	var warnings := setup.get_warnings()
	for expected: String in [
		"slot 2 (team 0) repeats the team of slot 0",
		"slot 2 (team 0) is a second local slot",
		"slot 2 (team 0) starts at index 9, but the map has no start with that index (starts: [0, 1])",
		"slot 2 (team 0) has unknown faction 'bronze'",
		"slot 2 (team 0) starts with a negative amount of 'gold'",
		"slot 2 (team 0) starting unit 'ghost' has no scene",
		"slot 2 (team 0) starting unit 'armor' is not a unit or building",
		"slot 2 (team 0) starting unit 2 is empty",
		"slot 3 (team 4) uses the ai controller, which is not supported yet",
		"slot 3 (team 4) shares start 1 with slot 1",
		"slot 4 is empty",
		"rule of alliance 2 is key_entity without a tag",
		"rule of alliance 3 has unknown type 'conquest'",
	]:
		assert_bool(warnings.has(expected)).override_failure_message("missing: %s\nin %s" % [expected, warnings]).is_true()
	assert_int(warnings.size()).is_equal(13)
	var results := CohorsValidation.validate_resource(setup)
	assert_int(results.size()).is_equal(13)
	assert_bool(CohorsValidation.has_errors(results)).is_true()


func test_validation_of_an_empty_setup() -> void:
	assert_array(Array(MatchSetup.new().get_warnings())).contains_exactly(["no map scene", "no player slots"])


func test_validation_of_faction_doctrines() -> void:
	var setup := _setup_1v1()
	setup.factions[&"broken"] = {"modifiers": [3], "capabilities": "strategic.barrage"}
	assert_array(Array(setup.get_warnings())).contains_exactly([
		"faction 'broken' modifiers must be an Array of Dictionaries",
		"faction 'broken' capabilities must be an Array of ids",
	])


func test_map_starts_are_read_without_instantiating_the_map() -> void:
	var setup := MatchSetup.new()
	assert_array(Array(setup.get_map_start_indices())).is_empty()
	setup.map = load(MAP_2D)
	assert_array(Array(setup.get_map_start_indices())).contains_exactly([0, 1])
	# Instanced start scenes count, and an index the outer scene sets wins.
	setup.map = load(MAP_NESTED)
	assert_array(Array(setup.get_map_start_indices())).contains_exactly([5, 7])


func test_a_map_definition_gives_the_starts() -> void:
	var definition := MapDefinition.new()
	for plane: Vector2 in [Vector2(20, 30), Vector2(200, 40)]:
		var map_slot := MapPlayerSlot.new()
		map_slot.start_position = plane
		definition.slots.append(map_slot)
	var setup := _setup_1v1()
	setup.map_definition = definition
	assert_array(Array(setup.get_map_start_indices())).contains_exactly([0, 1])
	assert_array(Array(setup.get_warnings())).is_empty()
	var result := _loader().load_match(setup, _world())
	assert_array(Array(result.errors)).is_empty()
	# The definition's positions are relative to the map root at (100, 50); the markers are not read.
	assert_vector(result.starts[BLUE]).is_equal_approx(Vector2(120, 80), Vector2.ONE * 0.001)
	assert_vector(result.starts[RED]).is_equal_approx(Vector2(300, 90), Vector2.ONE * 0.001)
	for unit: Node2D in result.units[BLUE]:
		assert_float(unit.global_position.distance_to(Vector2(120, 80))).is_equal_approx(32.0, 0.001)
	# A start the definition does not have fails validation, naming the slot.
	setup.slots[1].start_index = 2
	assert_bool(setup.get_warnings().has("slot 1 (team 1) starts at index 2, but the map has no start with that index (starts: [0, 1])")).is_true()


func test_unlisted_alliances_use_elimination() -> void:
	var setup := _setup_1v1()
	assert_dict(setup.condition_for(0)).is_equal({"type": "key_entity", "tag": "hq"})
	assert_dict(setup.condition_for(5)).is_equal({"type": "elimination"})
	setup.condition_for(5)["type"] = "changed"
	assert_dict(MatchSetup.DEFAULT_CONDITION).is_equal({"type": "elimination"})


# --- MatchSession ---

func test_match_ended_fires_once_with_the_result() -> void:
	var setup := _setup_1v1()
	var result := _loader().load_match(setup, _world())
	assert_bool(result.is_ok()).is_true()
	var session := MatchSession.new(setup, result)
	assert_object(session.setup).is_same(setup)
	assert_object(session.load_result).is_same(result)
	var ends: Array[Dictionary] = []
	session.match_ended.connect(func(end: Dictionary) -> void: ends.append(end))
	assert_bool(session.commit(1)).is_false()
	assert_bool(session.check()).is_false()
	# Red's worker dies: red still has its HQ.
	assert_bool(result.rules.report_destroyed(result.units[RED][1].entity_id)).is_true()
	assert_bool(session.commit(2)).is_false()
	assert_bool(session.ended).is_false()
	# Red's HQ dies: blue wins.
	assert_bool(result.rules.report_destroyed(result.units[RED][0].entity_id)).is_true()
	assert_bool(session.commit(3)).is_true()
	assert_bool(session.commit(4)).is_true()
	assert_bool(session.check(5)).is_true()
	assert_int(ends.size()).is_equal(1)
	assert_bool(session.ended).is_true()
	assert_dict(session.end_result).is_equal(ends[0])
	assert_array(Array(ends[0]["winners"])).contains_exactly([BLUE])
	assert_int(ends[0]["alliance"]).is_equal(0)
	assert_bool(ends[0]["draw"]).is_false()
	assert_array(Array(ends[0]["defeated"])).contains_exactly([RED])
	assert_int(ends[0]["tick"]).is_equal(3)
	assert_int(ends[0]["local_team"]).is_equal(BLUE)
	assert_str(ends[0]["outcome"]).is_equal("victory")


func test_check_after_the_host_commits_the_rules_reports_a_defeat() -> void:
	var setup := _setup_1v1()
	var result := _loader().load_match(setup, _world())
	var session := MatchSession.new(setup, result)
	var ends: Array[Dictionary] = []
	session.match_ended.connect(func(end: Dictionary) -> void: ends.append(end))
	assert_bool(result.rules.report_destroyed(result.units[BLUE][0].entity_id)).is_true()
	assert_bool(result.rules.commit(9)).is_true()
	assert_bool(session.check()).is_true()
	assert_bool(session.check()).is_true()
	assert_int(ends.size()).is_equal(1)
	assert_int(ends[0]["tick"]).is_equal(-1)
	assert_str(ends[0]["outcome"]).is_equal("defeat")
	assert_array(Array(ends[0]["winners"])).contains_exactly([RED])
