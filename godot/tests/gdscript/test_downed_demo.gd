extends GdUnitTestSuite
## #455: the downed and rescue demo plays headless in 2D and 3D: the turret puts all three soldiers down (no
## destruction), the medic rescues the first two, the third bleeds out while the medic works on the second, with
## the kill for the turret, ENTITY_DESTROYED comes exactly once, and both dimensions play the same ticks.

const SCENES := {2: "res://demo/downed/downed_2d.tscn", 3: "res://demo/downed/downed_3d.tscn"}


func _play(dimension: int) -> Dictionary:
	var demo: Node = load(SCENES[dimension]).instantiate()
	demo.auto_step = false
	add_child(demo)
	var events: Array[GameEvent] = []
	demo.channel.subscribe(func(e: GameEvent) -> void: events.append(e))
	var steps := 0
	while not demo.completed and steps < 1000:
		demo.step()
		steps += 1
	var result := {"demo": demo, "events": events, "steps": steps}
	return result


func _named(events: Array[GameEvent], event_name: StringName) -> Array[GameEvent]:
	return events.filter(func(e: GameEvent) -> bool: return e.name == event_name)


@warning_ignore("unused_parameter")
func test_the_medic_rescues_two_and_the_third_bleeds_out(dimension: int, _name: String,
		test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var run := _play(dimension)
	var demo: Node = run["demo"]
	var events: Array[GameEvent] = run["events"]
	assert_bool(demo.completed).is_true()
	assert_int(_named(events, GameEvents.ENTITY_DOWNED).size()).is_equal(3)
	assert_int(_named(events, GameEvents.ENTITY_RESCUED).size()).is_equal(2)
	var deaths := _named(events, GameEvents.ENTITY_DESTROYED)
	assert_int(deaths.size()).is_equal(1)
	var charlie: Node = demo.soldiers[2]
	assert_int(deaths[0].subject).is_equal(charlie.entity_id)
	assert_int(deaths[0].other).is_equal(demo.turret.entity_id)
	assert_str(deaths[0].payload["cause"]).is_equal("bled_out")
	for rescued in _named(events, GameEvents.ENTITY_RESCUED):
		assert_int(rescued.other).is_equal(demo.medic.entity_id)
		assert_int(rescued.payload["health"]).is_equal(20)
	assert_int(demo.outcomes.size()).is_equal(3)
	# Charlie bleeds out while the medic still works on Bravo.
	assert_str(demo.outcomes[0]).starts_with("Alpha rescued by Medic")
	assert_str(demo.outcomes[1]).starts_with("Charlie lost (bled_out)")
	assert_str(demo.outcomes[1]).ends_with("kill: Turret")
	assert_str(demo.outcomes[2]).starts_with("Bravo rescued by Medic")
	# Both rescued soldiers fall back all the way, Bravo too although it is rescued last.
	for i in [0, 1]:
		assert_float(demo._plane(demo.soldiers[i]).x).is_equal_approx(demo.RETREAT_X, 0.001)
	demo.free()


func test_2d_and_3d_play_the_same_ticks() -> void:
	# One world at a time: each demo holds its own EntityRegistry.
	var flat := _play(2)
	var flat_outcomes: Array = flat["demo"].outcomes.duplicate()
	flat["demo"].free()
	var deep := _play(3)
	assert_array(deep["demo"].outcomes).is_equal(flat_outcomes)
	assert_int(deep["steps"]).is_equal(flat["steps"])
	deep["demo"].free()
