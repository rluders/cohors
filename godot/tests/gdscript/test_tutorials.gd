extends GdUnitTestSuite
## M7-03: every `gdscript title="..."` block of website/content/docs/tutorials/*.mdx is extracted and run
## in 2D and 3D, so a tutorial that stops working fails here. The tutorials tell readers to save scripts in
## `res://tutorial/`; this suite writes them to `user://tutorial_test_<process id>/` instead (the tutorial paths are
## rewritten), so it never touches a developer's own `res://tutorial/` and never leaves files in the
## project that a desktop export could pick up. The folder is named after the process, so two test runs that
## share one user-data directory never clear each other's fixtures.

var TUTORIAL_DIR := "user://tutorial_test_%d" % OS.get_process_id()
const PROJECT_DIR := "res://tutorial/"
const DOCS := "../website/content/docs/tutorials"
const DIMENSIONS := [[2, "2d"], [3, "3d"]]

var _written: Array[String] = []


func _clear_fixtures() -> void:
	var dir := ProjectSettings.globalize_path(TUTORIAL_DIR)
	for file in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))  # only files this suite wrote, in its own folder


func before_test() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TUTORIAL_DIR))
	_clear_fixtures()  # leftovers of an interrupted run
	var docs_dir := ProjectSettings.globalize_path("res://").path_join(DOCS).simplify_path()
	var blocks := {}
	for file in DirAccess.get_files_at(docs_dir):
		if file.ends_with(".mdx"):
			var text := FileAccess.get_file_as_string(docs_dir.path_join(file))
			var pattern := RegEx.create_from_string("(?s)```gdscript title=\"([^\"]+)\"\\n(.*?)```")
			for found in pattern.search_all(text):
				blocks[found.get_string(1)] = found.get_string(2)
	assert_bool(blocks.is_empty()).override_failure_message("no tutorial code blocks found in " + docs_dir).is_false()
	# The units tutorial ends with an untitled "temporary" click-to-move handler that units.gd keeps for the
	# next pages; later tutorials must override it, so the fixture carries it exactly as a reader has it.
	var units_text := FileAccess.get_file_as_string(docs_dir.path_join("units.mdx"))
	var handler := RegEx.create_from_string("(?s)```gdscript\\n(func _unhandled_input.*?)```").search(units_text)
	assert_object(handler).override_failure_message("the temporary click handler of units.mdx is missing").is_not_null()
	blocks["units.gd"] = (blocks["units.gd"] as String).rstrip("\n") + "\n\n\n" + handler.get_string(1)
	for title: String in blocks:
		var path := TUTORIAL_DIR.path_join(title)
		var out := FileAccess.open(path, FileAccess.WRITE)
		out.store_string((blocks[title] as String).replace(PROJECT_DIR, TUTORIAL_DIR + "/"))
		out.close()
		_written.append(path)


func after_test() -> void:
	_clear_fixtures()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TUTORIAL_DIR))  # empty by now
	_written.clear()


func _boot(script_name: String, dimension: int) -> Node:
	var script: GDScript = ResourceLoader.load(TUTORIAL_DIR.path_join(script_name), "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_object(script).override_failure_message(script_name + " does not parse").is_not_null()
	assert_bool(script.can_instantiate()).override_failure_message(script_name + " does not compile").is_true()
	var root := Node.new()
	root.set_script(script)
	root.set("dimension", dimension)
	add_child(root)
	auto_free(root)
	await get_tree().physics_frame
	return root


func _frames(count: int) -> void:
	for i in count:
		await get_tree().physics_frame


## Waits physics frames until `condition` holds, at most `max_count`.
func _until(condition: Callable, max_count: int) -> void:
	for i in max_count:
		if condition.call():
			return
		await get_tree().physics_frame


## Like _frames, four times as fast: the ticks keep their length of 1/60 s of game time.
func _run_ticks(count: int) -> void:
	var ticks := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = ticks * 4
	Engine.time_scale = 4.0
	await _frames(count)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = ticks


func test_install_check_passes() -> void:
	var root := Node.new()
	root.set_script(ResourceLoader.load(TUTORIAL_DIR.path_join("install_check.gd"), "", ResourceLoader.CACHE_MODE_IGNORE))
	add_child(root)
	auto_free(root)
	assert_array(root.problems).is_empty()


func test_world_has_a_registry_and_a_surface(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("world.gd", dimension)
	assert_object(world.registry).is_not_null()
	assert_int(get_tree().get_nodes_in_group("surface").size()).is_equal(1)
	assert_bool(InputMap.has_action("select") and InputMap.has_action("command")).is_true()


func test_units_get_ids_and_walk(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("units.gd", dimension)
	assert_int(world.units.size()).is_equal(4)
	for unit in world.units:
		assert_bool(EntityId.is_valid(unit.entity_id)).is_true()
	var start: Vector2 = world.units[0].spatial.get_sim_position()
	world.move_unit(world.units[0], Vector2(10.5, 24.5))
	await _frames(60)
	assert_bool(world.units[0].is_moving() or world.units[0].spatial.get_sim_position().distance_to(start) > 0.5).is_true()
	assert_float(world.units[0].spatial.get_sim_position().distance_to(start)).is_greater(0.5)


func test_select_and_order(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("orders.gd", dimension)
	var ids: Array[int] = world.unit_ids()
	world.selection.select_ids(ids)
	assert_array(world.selection.get_selected_ids()).is_equal(ids)
	var start: Vector2 = world.units[0].spatial.get_sim_position()
	assert_bool(world.order_move(Vector2(12.5, 24.5))).is_true()
	await _frames(60)
	assert_array(world.order_log).contains([GameEvents.ORDER_ISSUED])
	assert_float(world.units[0].spatial.get_sim_position().distance_to(start)).is_greater(0.5)
	# An order with an empty selection is rejected with a reason, not dropped.
	world.selection.clear_selection()
	world.order_move(Vector2(12.5, 24.5))
	await _frames(3)
	assert_array(world.order_log).contains([GameEvents.ORDER_FAILED])


func test_navigation_routes_around_walls(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("navigation.gd", dimension)
	assert_array(world.navigation_profile.get_warnings()).is_empty()
	assert_int(world.grid_runtime.get("Grid").blocked_count()).is_greater(0)
	assert_object(world.overlay).is_not_null()
	world.selection.select_ids(world.unit_ids())
	var start: Vector2 = world.units[0].spatial.get_sim_position()
	world.order_move(Vector2(30.5, 5.5))
	await _frames(120)
	var position: Vector2 = world.units[0].spatial.get_sim_position()
	assert_float(position.distance_to(start)).is_greater(2.0)
	assert_bool(world.is_blocked(int(position.x), int(position.y))).is_false()


func test_vision_reveals_and_hides_an_enemy(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("vision.gd", dimension)
	await _frames(3)
	assert_bool(world.enemy.visible).is_false()
	# Put the enemy next to a unit: in sight, no wall between.
	var near: Vector2 = world.units[0].spatial.get_sim_position() + Vector2(2, 0)
	world.enemy.position = world.to_world(near)
	await _frames(3)
	assert_bool(world.enemy.visible).is_true()
	assert_int(world.reveal_batches).is_greater(0)
	assert_bool(world.sees(Vector2i(int(near.x), int(near.y)))).is_true()
	world.enemy.position = world.to_world(Vector2(30.5, 5.5))
	await _frames(3)
	assert_bool(world.enemy.visible).is_false()
	assert_int(world.hide_batches).is_greater(0)


## Puts the enemy where nothing blocks the way, `distance` from the first unit.
func _place_enemy(world: Node, distance: float) -> void:
	world.enemy.position = world.to_world(world.units[0].spatial.get_sim_position() + Vector2(0, -distance))


func test_combat_idle_units_attack_what_they_see(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("combat.gd", dimension)
	await _run_ticks(10)
	assert_array(world.combat_log).override_failure_message("the enemy is out of sight").is_empty()
	_place_enemy(world, 6.0)
	await _run_ticks(400)
	assert_array(world.combat_log).contains([GameEvents.DAMAGE_APPLIED, GameEvents.ENTITY_DESTROYED])
	assert_bool(is_instance_valid(world.enemy)).is_false()


func test_combat_a_move_order_is_not_interrupted(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("combat.gd", dimension)
	world.health_of(world.enemy).max_health = 100000
	world.health_of(world.enemy)._ready()
	world.weapon_of(world.enemy).stance = UnitStances.Stance.PASSIVE
	var unit: Node = world.units[0]
	world.selection.select_ids([unit.entity_id] as Array[int])
	world.order_move(Vector2(10.5, 12.5))
	await _frames(5)
	_place_enemy(world, 5.0)
	await _run_ticks(60)
	assert_object(world.weapon_of(unit).get_acquired_target()).is_null()
	assert_bool(unit.is_moving()).is_true()
	await _run_ticks(300)
	assert_bool(unit.is_moving()).is_false()
	assert_int(world.weapon_of(unit).stance).is_equal(UnitStances.Stance.AGGRESSIVE)


func test_combat_attack_order_chases_and_kills(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("combat.gd", dimension)
	var unit: Node = world.units[0]
	_place_enemy(world, 12.0)
	world.weapon_of(world.enemy).stance = UnitStances.Stance.PASSIVE
	world.selection.select_ids([unit.entity_id] as Array[int])
	assert_bool(world.order_attack(world.enemy)).is_true()
	# CommandManager delivers the order in _process, so the number of physics frames before it arrives varies.
	await _until(func() -> bool: return world.attack_orders.has(unit), 30)
	assert_dict(world.attack_orders).contains_keys([unit])
	await _run_ticks(600)
	assert_bool(is_instance_valid(world.enemy)).is_false()
	assert_dict(world.attack_orders).is_empty()
	assert_int(world.weapon_of(unit).stance).is_equal(UnitStances.Stance.AGGRESSIVE)


func test_combat_attack_move_fights_and_goes_on(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("combat.gd", dimension)
	_place_enemy(world, 10.0)
	var goal := Vector2(5.5, 4.5)
	world.selection.select_ids(world.unit_ids())
	assert_bool(world.order_attack_move(goal)).is_true()
	await _run_ticks(720)
	assert_bool(is_instance_valid(world.enemy)).is_false()
	assert_dict(world.routes).is_empty()
	for unit in world.units:
		assert_float(unit.spatial.get_sim_position().distance_to(goal)).is_less(world.ARRIVED + 1.0)


func test_abilities_sprint_is_fast_and_ends(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("abilities.gd", dimension)
	var unit: Node = world.units[0]
	var other: Node = world.units[2]
	world.use_sprint(unit)
	await _frames(2)
	assert_array(world.ability_log).is_equal(["sprint Succeeded"])
	assert_int(world.energy).is_equal(75)
	assert_float(world.cooldown_of(unit, world.SPRINT_SLOT)).is_greater(9.0)
	var starts := [unit.spatial.get_sim_position(), other.spatial.get_sim_position()]
	for walker: Node in [unit, other]:
		world.move_unit(walker, walker.spatial.get_sim_position() + Vector2(0, -18))
	await _run_ticks(90)
	var fast: float = unit.spatial.get_sim_position().distance_to(starts[0])
	var normal: float = other.spatial.get_sim_position().distance_to(starts[1])
	assert_float(fast / normal).is_between(1.3, 1.6)
	# The boost has ended: on a free lane the unit walks at the speed of its profile again.
	await _run_ticks(100)
	world.move_unit(unit, unit.spatial.get_sim_position() + Vector2(7, 0))
	await _run_ticks(40)
	var from: Vector2 = unit.spatial.get_sim_position()
	await _run_ticks(30)
	assert_float(unit.spatial.get_sim_position().distance_to(from)).is_equal_approx(world.movement_profile.max_speed * 0.5, 0.1)
	# A second use during the cooldown is refused and costs nothing.
	world.use_sprint(unit)
	await _frames(2)
	assert_int(world.energy).is_equal(75)


func test_abilities_sprint_is_a_timed_status_effect(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("abilities.gd", dimension)
	var unit: Node = world.units[0]
	world.use_sprint(unit)
	await _frames(2)
	var sprint: Array = world.status_effects.get_effects(unit.entity_id)
	assert_int(sprint.size()).is_equal(1)
	assert_str(sprint[0]["effect"]).is_equal("sprint")
	assert_int(sprint[0]["expires_at_tick"] - sprint[0]["start_tick"]).is_equal(world.SPRINT_SECONDS * world.TICKS_PER_SECOND)
	await _run_ticks(world.SPRINT_SECONDS * world.TICKS_PER_SECOND)
	assert_int(world.status_effects.get_active_count()).is_equal(0)
	assert_array(world.ability_log).is_equal(["sprint Succeeded", "sprint Expired"])


func test_abilities_strike_checks_range_and_energy(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("abilities.gd", dimension)
	for unit: Node in world.fighters():
		world.weapon_of(unit).stance = UnitStances.Stance.PASSIVE
	world.use_strike(world.units[0], world.enemy)  # out of range
	await _frames(2)
	assert_int(world.energy).is_equal(100)
	assert_int(world.health_of(world.enemy).current_health).is_equal(100)
	_place_enemy(world, 5.0)
	await _frames(2)
	for unit: Node in world.units.slice(0, 3):
		world.use_strike(unit, world.enemy)
	await _frames(2)
	# 100 energy pays for two strikes of 40; the third is refused.
	assert_int(world.energy).is_equal(20)
	assert_int(world.health_of(world.enemy).current_health).is_equal(20)
	assert_int(world.ability_log.count("strike Succeeded")).is_equal(2)


func test_economy_pays_for_and_produces_a_unit(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("economy.gd", dimension)
	assert_bool(world.queue_unit()).override_failure_message("no building yet").is_false()
	assert_bool(world.place_building(Vector2(10, 15))).is_true()
	assert_bool(world.place_building(Vector2(12, 15))).is_false()
	assert_bool(world.queue_unit()).override_failure_message("no gold yet").is_false()
	for i in 4:
		world.harvest()
	assert_int(world.gold()).is_equal(40)
	assert_bool(world.queue_unit()).is_true()
	assert_int(world.gold()).is_equal(0)
	world.production.advance(world.UNIT_SECONDS + 0.1)
	assert_int(world.units.size()).is_equal(1)
	assert_array(world.production_log.slice(0, 2)).is_equal([GameEvents.PRODUCTION_QUEUED, GameEvents.PRODUCTION_STARTED])
	assert_array(world.production_log).contains([GameEvents.PRODUCTION_COMPLETED])
	assert_array(world.economy_log).contains([GameEvents.RESOURCE_COLLECTED])
	# Cancel refunds in full, then the mine depletes once.
	for i in 4:
		world.harvest()
	assert_bool(world.queue_unit()).is_true()
	assert_int(world.cancel_unit()).is_equal(world.UNIT_COST)
	for i in 10:
		world.harvest()
	assert_int(world.gold()).is_equal(world.START_GOLD - world.UNIT_COST)  # the first unit was paid and kept
	assert_bool(world.mine.is_depleted).is_true()
	assert_int(world.economy_log.count(GameEvents.RESOURCE_DEPLETED)).is_equal(1)


func _screen_of(world: Node, ground: Vector2) -> Vector2:
	if world.dimension == SpatialDimension.DIM_2D:
		return world.get_viewport().get_canvas_transform() * ground
	return world.get_viewport().get_camera_3d().unproject_position(world.to_world(ground))


func test_a_selection_click_does_not_move_units(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("orders.gd", dimension)
	var starts: Array[Vector2] = []
	for unit in world.units:
		starts.append(unit.spatial.get_sim_position())
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	world._unhandled_input(click)
	await _frames(30)
	for i in world.units.size():
		assert_float(world.units[i].spatial.get_sim_position().distance_to(starts[i])).is_less(0.01)


func test_click_selects_a_unit_and_right_click_moves_it_over_the_ground(dimension: int, _name: String, test_parameters := DIMENSIONS) -> void:
	var world := await _boot("orders.gd", dimension)
	await _frames(2)
	var unit: Node = world.units[0]
	var start: Vector2 = unit.spatial.get_sim_position()
	# Layer 2 (the unit's pick body) answers a selection click; the ground is not selectable.
	world.selection.select_at(_screen_of(world, start))
	assert_array(world.selection.get_selected_ids()).is_equal([unit.entity_id])
	# Layer 1 (the ground) answers the order, although the unit's pick body is on another layer.
	var target := start + Vector2(8, -8)  # inside the 40 x 30 ground
	var issued: Array = world.commands.issue_at(_screen_of(world, target))
	assert_int(issued.size()).is_equal(1)
	await _frames(90)
	assert_float(unit.spatial.get_sim_position().distance_to(start)).is_greater(1.0)
	assert_array(world.order_log).contains([GameEvents.ORDER_ISSUED])
