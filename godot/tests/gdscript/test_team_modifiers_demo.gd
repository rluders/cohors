extends GdUnitTestSuite
## M10-04: the team modifiers demo shows two teams with isolated passive modifiers and strategic capabilities,
## activated through the ability runtime, with no commander entity, in 2D and 3D.

const SCENES := {2: "res://demo/teams/team_modifiers_2d.tscn", 3: "res://demo/teams/team_modifiers_3d.tscn"}


func _boot(dimension: int) -> Node:
	var demo: Node = (load(SCENES[dimension]) as PackedScene).instantiate()
	add_child(demo)
	# The test owns the ticks.
	demo.set_physics_process(false)
	return auto_free(demo)


func test_two_teams_hold_isolated_doctrines(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	# Red units x1.5, blue units +0.25, over the same base value.
	assert_array(Array(demo.unit_build_speeds())).contains_exactly([1.5, 1.5, 1.5, 1.25, 1.25, 1.25])
	assert_array(Array(demo.teams.get_capabilities(demo.RED))).contains_exactly([demo.BARRAGE])
	assert_array(Array(demo.teams.get_capabilities(demo.BLUE))).contains_exactly([demo.RECON])


func test_strategic_capabilities_run_through_the_ability_runtime(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	demo.barrage(Vector2(12, 6))
	demo.recon()
	demo.step()
	assert_str(demo.events[-2]).contains("team 1 barrage at (12.0, 6.0)")
	assert_str(demo.events[-1]).contains("team 2 recon sweep")
	assert_int(demo.teams.get_cooldown_remaining(demo.RED, demo.BARRAGE)).is_equal(90)
	# The runtime's cooldown refuses the next barrage; the demo logs the runtime outcome.
	demo.barrage(Vector2(1, 1))
	demo.step()
	assert_str(demo.events[-1]).contains("OnCooldown")


func test_revoke_and_elimination_remove_every_effect(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	demo.toggle_red_doctrine()
	demo.eliminate_blue()
	demo.step()
	assert_array(Array(demo.unit_build_speeds())).contains_exactly([1.0, 1.0, 1.0, 1.0, 1.0, 1.0])
	assert_int(demo.teams.get_modifier_count()).is_equal(0)
	demo.barrage(Vector2(3, 3))
	demo.recon()
	demo.step()
	assert_str(demo.events[-2]).contains("CapabilityNotHeld")
	assert_str(demo.events[-1]).contains("TeamEliminated")
	# The red doctrine comes back whole; blue stays eliminated.
	demo.toggle_red_doctrine()
	demo.step()
	assert_array(Array(demo.unit_build_speeds())).contains_exactly([1.5, 1.5, 1.5, 1.0, 1.0, 1.0])
	assert_bool(demo.teams.is_eliminated(demo.BLUE)).is_true()


func test_recon_gives_blue_units_a_timed_buff_through_the_status_effect_bridge(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(dimension)
	demo.recon()
	demo.step()  # tick 2 (_ready ran tick 1): the rush starts and lasts through tick 91
	assert_array(Array(demo.unit_build_speeds())).contains_exactly([1.5, 1.5, 1.5, 1.75, 1.75, 1.75])
	assert_int(demo.effects.get_active_count()).is_equal(3)
	for i in demo.RUSH_TICKS - 1:
		demo.step()
	assert_array(Array(demo.unit_build_speeds())).contains_exactly([1.5, 1.5, 1.5, 1.75, 1.75, 1.75])
	demo.step()  # tick 92
	assert_array(Array(demo.unit_build_speeds())).contains_exactly([1.5, 1.5, 1.5, 1.25, 1.25, 1.25])
	assert_int(demo.effects.get_active_count()).is_equal(0)
	assert_str(demo.events[-1]).is_equal("tick 92: recon rush ended (Expired)")
