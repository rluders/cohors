extends GdUnitTestSuite
## M6-07: the base-builder demo runs its critical loop in 2D and 3D from the public modules, and no
## genre demo script (base builder, combat and squads, squads) touches a private framework member.
## The combat and squads scenario (M6-08) has its own smoke test: test_combat_demo.gd.

const BASE_BUILDER := {2: "res://demo/base_builder/base_builder_2d.tscn", 3: "res://demo/base_builder/base_builder_3d.tscn"}
const MAX_STEPS := 1500


func _boot(path: String) -> Node:
	var scene: Node = (load(path) as PackedScene).instantiate()
	scene.autoplay = false
	add_child(scene)
	return auto_free(scene)


func test_base_builder_loop_completes(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	assert_bool(demo.queue_unit()).override_failure_message("queueing needs a building").is_false()
	assert_bool(demo.place_building(Vector2(-4, 0))).is_true()
	assert_bool(demo.place_building(Vector2(0, 0))).is_false()
	# No gold yet: the harvest has to pay for the unit.
	assert_int(demo.gold()).is_equal(0)
	assert_bool(demo.queue_unit()).is_false()
	var steps := 0
	while not demo.queue_unit() and steps < MAX_STEPS:
		demo.step()
		steps += 1
	while demo.units.is_empty() and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_int(demo.units.size()).is_equal(1)
	assert_bool(demo.production.is_empty()).is_true()
	# E-05 and E-06 reached the channels in order.
	assert_array(demo.log_economy).contains([GameEvents.RESOURCE_COLLECTED])
	assert_array(demo.log_production.slice(0, 2)).is_equal([GameEvents.PRODUCTION_QUEUED, GameEvents.PRODUCTION_STARTED])
	assert_array(demo.log_production).contains([GameEvents.PRODUCTION_PROGRESS, GameEvents.PRODUCTION_COMPLETED])


func test_base_builder_resource_depletes_and_cancel_refunds(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	demo.place_building(Vector2(-4, 0))
	for i in 600:
		demo.step()
	assert_bool(demo.mine.is_depleted).is_true()
	assert_int(demo.gold()).is_equal(demo.START_GOLD)
	assert_array(demo.log_economy).contains([GameEvents.RESOURCE_DEPLETED])
	var before: int = demo.gold()
	assert_bool(demo.queue_unit()).is_true()
	assert_int(demo.gold()).is_equal(before - demo.unit_entry().cost["gold"])
	assert_int(demo.cancel_unit()).is_equal(demo.unit_entry().cost["gold"])
	assert_int(demo.gold()).is_equal(before)
	assert_bool(demo.production.is_empty()).is_true()


## #406: the demo's gold is the team stock, and each change reaches the economy channel as STOCK_CHANGED.
func test_base_builder_team_stock_forwards_stock_changed(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	var stock: int = demo.economy.stock_of_team(demo.TEAM)
	assert_int(stock).is_not_equal(-1)
	assert_int(demo.economy.create_team_stock(demo.TEAM, -1)).is_equal(-1)
	demo.place_building(Vector2(-4, 0))
	var cost: int = demo.unit_entry().cost["gold"]
	while demo.gold() < cost:
		demo.step()
	demo.economy_events.clear()
	var before: int = demo.gold()
	assert_bool(demo.queue_unit()).is_true()
	var stock_events: Array = demo.economy_events.filter(func(e: GameEvent) -> bool: return e.name == GameEvents.STOCK_CHANGED)
	assert_int(stock_events.size()).is_equal(1)
	var event: GameEvent = stock_events[0]
	assert_str(event.validate()).is_empty()
	assert_dict(event.payload).is_equal({"team": demo.TEAM, "type": "gold", "amount": before - cost, "delta": -cost})
	# A harvest drop-off deposits into the same stock and is forwarded too.
	demo.economy_events.clear()
	while demo.gold() == before - cost:
		demo.step()
	var deposits: Array = demo.economy_events.filter(func(e: GameEvent) -> bool: return e.name == GameEvents.STOCK_CHANGED)
	assert_int(deposits.size()).is_equal(1)
	assert_int(deposits[0].payload["delta"]).is_equal(demo.HARVEST_AMOUNT)
	assert_int(deposits[0].payload["amount"]).is_equal(demo.gold())


func test_base_builder_population_blocks_the_third_unit_until_one_is_removed(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	demo.place_building(Vector2(-4, 0))
	assert_int(demo.population.capacity(demo.TEAM)).is_equal(demo.BUILDING_POPULATION)
	for i in 600:
		demo.step()
	# Gold for three units; the building provides two.
	for i in 3:
		assert_bool(demo.queue_unit()).is_true()
	var steps := 0
	while demo.units.size() < 2 and steps < MAX_STEPS:
		demo.step()
		steps += 1
	demo.step()
	assert_int(demo.units.size()).is_equal(2)
	assert_bool(demo.production.is_population_blocked()).is_true()
	assert_int(demo.production.get_count()).is_equal(1)
	assert_int(demo.population.used(demo.TEAM)).is_equal(2)
	assert_array(demo.log_production).contains([GameEvents.PRODUCTION_BLOCKED])
	assert_array(demo.log_economy).contains([GameEvents.POPULATION_CHANGED])
	# A unit dies: the held unit starts and is produced.
	assert_bool(demo.remove_unit()).is_true()
	while demo.units.size() < 2 and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_int(demo.units.size()).is_equal(2)
	assert_bool(demo.production.is_empty()).is_true()
	assert_int(demo.population.used(demo.TEAM)).is_equal(2)


## #412: the HUD's resource bar shows the team's gold and population from their signals, and highlights
## population while it blocks the queue; it stops the mouse so clicks on it never reach the world.
func test_base_builder_resource_bar_follows_gold_and_population(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	var bar: ResourceBar = demo.resource_bar
	assert_object(HudContext.find_for(bar)).is_same(demo.hud)
	assert_array(Array(demo.hud.warnings)).is_empty()
	assert_int(bar.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	var gold_label := bar.get_item("gold").get_node(^"Amount") as Label
	var pop_label := bar.get_population_item().get_node(^"Amount") as Label
	assert_str(gold_label.text).is_equal("gold 0")
	demo.place_building(demo.BUILDING_GROUND)
	for i in 600:
		demo.step()
	assert_str(gold_label.text).is_equal("gold %d" % demo.gold())
	assert_str(pop_label.text).is_equal("pop 0 / %d" % demo.BUILDING_POPULATION)
	for i in 3:
		demo.queue_unit()
	var steps := 0
	while demo.units.size() < 2 and steps < MAX_STEPS:
		demo.step()
		steps += 1
	demo.step()
	assert_bool(demo.production.is_population_blocked()).is_true()
	assert_bool(bar.model.is_population_blocked()).is_true()
	assert_str(pop_label.text).is_equal("pop 2 / 2")
	assert_str(String(pop_label.theme_type_variation)).is_equal(String(ResourceBar.WARNING_VARIATION))
	assert_str(gold_label.text).is_equal("gold %d" % demo.gold())
	# A unit dies: the held unit starts and the highlight goes.
	demo.remove_unit()
	demo.step()
	assert_bool(bar.model.is_population_blocked()).is_false()
	assert_str(String(pop_label.theme_type_variation)).is_empty()


## #414: the HUD's control group bar and production queue in the base builder: the placed building is selected
## and saved as group 1, its queue shows items, progress, the population block and the rally; footmen saved
## as group 2 leave it as they are removed; the rally button sets the rally through the CommandManager.
func test_base_builder_control_groups_and_production_queue(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	var bar: ControlGroupBar = demo.control_group_bar
	var queue: ProductionQueue = demo.production_queue
	assert_object(HudContext.find_for(bar)).is_same(demo.hud)
	assert_object(HudContext.find_for(queue)).is_same(demo.hud)
	assert_bool(queue.visible).is_false()
	demo.place_building(demo.BUILDING_GROUND)
	assert_array(Array(demo.hud.warnings)).is_empty()
	assert_bool(queue.visible).is_true()
	assert_str((bar.get_slot(1).get_node(^"Count") as Label).text).is_equal("1")
	assert_str((bar.get_slot(1).get_node(^"Kind") as Label).text).is_equal("Barracks")
	assert_str((queue.get_node(^"Column/Status/Rally") as Label).text).is_equal("Rally: Gold Mine")
	for i in 600:
		demo.step()
	for i in 3:
		demo.queue_unit()
	assert_int(queue.get_item_count()).is_equal(3)
	assert_str(queue.get_item(0).tooltip_text).starts_with("Footman (in progress).")
	demo.step()
	assert_float((queue.get_node(^"Column/Progress") as ProgressBar).value).is_greater(0.0)
	var steps := 0
	while demo.units.size() < 2 and steps < MAX_STEPS:
		demo.step()
		steps += 1
	demo.step()
	assert_int(queue.get_item_count()).is_equal(1)
	assert_bool((queue.get_node(^"Column/Status/Blocked") as Label).visible).is_true()
	# The footmen as group 2 (Ctrl+click on its slot): the queue hides, as no producer is selected.
	demo.selection.select_ids(demo.unit_ids)
	assert_bool(queue.visible).is_false()
	assert_bool(bar.model.press(2, false, true)).is_true()
	var count_2 := bar.get_slot(2).get_node(^"Count") as Label
	assert_str(count_2.text).is_equal("2")
	assert_str((bar.get_slot(2).get_node(^"Kind") as Label).text).is_equal("Footman")
	# A footman is removed (it dies): it leaves the group, and the held unit is produced.
	demo.remove_unit()
	await get_tree().process_frame
	assert_str(count_2.text).is_equal("1")
	# Group 1 brings the building back; a double click centres the camera on it.
	assert_bool(bar.model.press(1)).is_true()
	assert_bool(queue.visible).is_true()
	assert_bool(bar.model.press(1, true)).is_true()
	# The rally button: a MOVE targeting whose click reaches the building and sets a point rally.
	(queue.get_node(^"Column/Status/SetRally") as Button).pressed.emit()
	assert_bool(demo.commands.is_targeting()).is_true()
	demo.commands.cancel_targeting()
	var point: Variant = GenreDemoView.from_ground(2, Vector2(-4, 6))
	if dimension == 3:
		point = Vector3(-4, 0, 6)
	demo.commands.issue_hit({"position": point})
	demo.commands.dispatch()
	assert_str(String(demo.production.get_rally()["kind"])).is_equal(String(ProductionComponent.RALLY_POINT))
	assert_str((queue.get_node(^"Column/Status/Rally") as Label).text).is_equal("Rally: ground")


## #415: the command card shows the building's footman at its cell with its hotkey; it is disabled with the
## reason while gold is short, queues the unit through the card (click and Q), and shows no population room
## once the building's population is taken.
func test_base_builder_command_card_queues_the_footman(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	var card: CommandCard = demo.command_card
	assert_object(HudContext.find_for(card)).is_same(demo.hud)
	assert_int(card.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	assert_int(card.model.button_count()).override_failure_message("nothing selected yet").is_equal(0)
	demo.place_building(demo.BUILDING_GROUND)
	var button := card.get_cell_button(Vector2i(0, 0))
	assert_bool(button.visible).is_true()
	assert_str(button.text).is_equal("Footman")
	assert_str((button.get_node(^"Hotkey") as Label).text).is_equal("Q")
	assert_bool(button.disabled).is_true()
	assert_str(button.tooltip_text).contains("40 gold").contains("Not enough gold: 40 needed, 0 in stock")
	var steps := 0
	while demo.gold() < 80 and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_bool(button.disabled).is_false()
	button.pressed.emit()
	var key := InputEventKey.new()
	key.keycode = KEY_Q
	key.pressed = true
	card._shortcut_input(key)
	assert_int(demo.production.get_count()).is_equal(2)
	while demo.units.size() < 2 and steps < MAX_STEPS:
		demo.step()
		steps += 1
	# Both units hold the building's population: the next one has no room.
	assert_bool(button.disabled).is_true()
	assert_str(button.tooltip_text).contains("Not enough population")
	assert_array(Array(demo.hud.warnings)).is_empty()


## #344: the unit appears on a free exit cell (the rocks block the nearest ones), never inside the
## footprint, and the default entity rally sends it to the mine to harvest.
func test_base_builder_unit_exits_free_and_harvests_at_the_entity_rally(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	demo.place_building(demo.BUILDING_GROUND)
	assert_str(String(demo.production.get_rally()["kind"])).is_equal(String(ProductionComponent.RALLY_ENTITY))
	assert_int(demo.production.get_rally()["target"]).is_equal(demo.mine_host.entity_id)
	var exits: Array[Vector2] = []
	demo.production.production_completed.connect(func(_s: PackedScene, e: Vector2, _r: Dictionary) -> void:
		exits.append(GenreDemoView.to_ground(dimension, e)))
	var steps := 0
	while demo.units.is_empty() and steps < MAX_STEPS:
		demo.queue_unit()
		demo.step()
		steps += 1
	assert_int(exits.size()).is_equal(1)
	var exit: Vector2 = exits[0]
	assert_bool(demo.world.is_blocked(exit)).override_failure_message("exit %s is blocked" % exit).is_false()
	assert_vector(exit).is_equal_approx(Vector2(-2.5, 1.5), Vector2(0.001, 0.001))
	var unit: Node = demo.units[0]
	assert_vector(demo.ground_of(unit)).is_equal_approx(exit, Vector2(0.001, 0.001))
	assert_vector(demo.move_target(unit)).is_equal_approx(demo.MINE_GROUND, Vector2(0.001, 0.001))
	for i in 120:
		demo.step()
	assert_bool(demo.is_harvesting(unit)).is_true()


## #344: right-click on the ground is a point rally: the next unit walks there; the marker shows it.
func test_base_builder_point_rally_moves_the_produced_unit(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	demo.place_building(demo.BUILDING_GROUND)
	assert_bool(demo.rally_at(Vector2(-4, 6))).is_true()
	assert_str(String(demo.production.get_rally()["kind"])).is_equal(String(ProductionComponent.RALLY_POINT))
	demo.rally_markers.markers.refresh()
	assert_int(demo.rally_markers.markers.marker_count()).is_equal(1)
	var steps := 0
	while demo.units.is_empty() and steps < MAX_STEPS:
		demo.queue_unit()
		demo.step()
		steps += 1
	var unit: Node = demo.units[0]
	assert_vector(demo.move_target(unit)).is_equal_approx(Vector2(-4, 6), Vector2(0.001, 0.001))
	for i in 90:
		demo.step()
	assert_vector(demo.ground_of(unit)).is_equal_approx(Vector2(-4, 6), Vector2(0.001, 0.001))
	assert_bool(demo.is_harvesting(unit)).is_false()
	# Right-click on the mine returns to the entity rally.
	demo.rally_at(demo.MINE_GROUND + Vector2(0.5, 0))
	assert_int(demo.production.get_rally()["target"]).is_equal(demo.mine_host.entity_id)


## #403 acceptance: in the base builder the developer console gives gold, spawns a unit, speeds the tick up
## and reveals the fog, and every line reaches the log and the debug channel (CONSOLE_COMMAND).
func test_base_builder_console_gives_spawns_speeds_and_reveals(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	var console: DevConsole = demo.console_overlay.console
	console.print_to_output = false
	console.enabled = true # a debug build; release builds are covered in test_dev_console.gd
	assert_bool(console.execute("give gold 1000")["ok"]).is_true()
	assert_int(demo.gold()).is_equal(1000)
	assert_array(demo.economy_events.map(func(e: GameEvent) -> StringName: return e.name)).contains([GameEvents.STOCK_CHANGED])
	assert_bool(console.execute("spawn footman")["ok"]).is_true()
	assert_int(demo.units.size()).is_equal(1)
	assert_int(demo.population.used(demo.TEAM)).is_equal(demo.unit_entry().population)
	assert_bool(console.execute("speed 4")["ok"]).is_true()
	assert_float(demo.get_time_scale()).is_equal(4.0)
	# One frame of one step's length now runs four steps of the demo's tick.
	demo.autoplay = true
	var ticks: int = demo.tick
	demo._process(demo.STEP + 0.0001)
	assert_int(demo.tick - ticks).is_equal(4)
	demo.autoplay = false
	assert_bool(console.execute("reveal")["ok"]).is_true()
	assert_bool(demo.vision.reveal_fog).is_true()
	var fog: Image = demo.vision.get_fog_image()
	assert_int(Array(fog.get_data()).count(255)).is_equal(fog.get_width() * fog.get_height())
	var lines: Array[String] = ["give gold 1000", "spawn footman", "speed 4", "reveal"]
	assert_array(demo.log_console).is_equal(lines)
	for line in lines:
		assert_array(Array(console.get_log())).contains(["> " + line])


## #403: `finish` completes the unit in production through the queue, and `pause` / `step` drive the tick.
func test_base_builder_console_finishes_production_and_steps_while_paused(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	var console: DevConsole = demo.console_overlay.console
	console.print_to_output = false
	console.enabled = true
	demo.place_building(Vector2(-4, 0))
	console.execute("give gold 100")
	assert_bool(demo.queue_unit()).is_true()
	assert_bool(console.execute("finish")["ok"]).is_true()
	assert_int(demo.units.size()).is_equal(1)
	assert_bool(console.execute("pause")["ok"]).is_true()
	assert_bool(demo.is_paused()).is_true()
	var ticks: int = demo.tick
	demo.autoplay = true
	demo._process(demo.STEP * 3.0)
	demo.autoplay = false
	assert_int(demo.tick).is_equal(ticks)
	assert_bool(console.execute("step 2")["ok"]).is_true()
	assert_int(demo.tick - ticks).is_equal(2)


## #444: the building researches plate armor in its production queue; the upgrade pays from the team stock
## when it is applied and lands on the living footman and on the next one produced.
func test_base_builder_research_lands_on_living_and_later_units(dimension: int, _name: String, test_parameters := [[2, "2d"], [3, "3d"]]) -> void:
	var demo := _boot(BASE_BUILDER[dimension])
	assert_bool(demo.research()).override_failure_message("research needs a building").is_false()
	demo.place_building(Vector2(-4, 0))
	var steps := 0
	while not demo.queue_unit() and steps < MAX_STEPS:
		demo.step()
		steps += 1
	while demo.units.is_empty() and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_float(demo.armor_of(0)).is_equal(0.0)
	while demo.gold() < demo.RESEARCH_COST and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_bool(demo.research()).is_true()
	assert_bool(demo.research()).override_failure_message("one research in the queue at a time").is_false()
	assert_bool(demo.is_researching()).is_true()
	var paid := func() -> int:
		return demo.economy_events.filter(func(e: GameEvent) -> bool:
			return e.name == GameEvents.STOCK_CHANGED and e.payload["delta"] == -demo.RESEARCH_COST).size()
	while demo.is_researching() and steps < MAX_STEPS:
		assert_int(paid.call()).override_failure_message("the research pays when it is applied").is_equal(0)
		demo.step()
		steps += 1
	# The step that completed the research also applied it, paying once from the team stock.
	assert_bool(demo.upgrades.is_owned(demo.TEAM, demo.RESEARCH_ID)).override_failure_message(
		"refused: %s" % [demo.research_refusals]).is_true()
	assert_int(paid.call()).is_equal(1)
	assert_float(demo.armor_of(0)).is_equal(demo.ARMOR_BONUS)
	assert_bool(demo.research()).override_failure_message("an owned upgrade is not researched again").is_false()
	# The next footman is produced with the armor already on.
	while not demo.queue_unit() and steps < MAX_STEPS:
		demo.step()
		steps += 1
	while demo.units.size() < 2 and steps < MAX_STEPS:
		demo.step()
		steps += 1
	assert_int(demo.units.size()).is_equal(2)
	assert_float(demo.armor_of(1)).is_equal(demo.ARMOR_BONUS)


func test_demo_scripts_touch_no_private_member() -> void:
	var pattern := RegEx.create_from_string("[A-Za-z_\\)\\]]\\._[a-z]")
	for dir in ["res://demo/base_builder", "res://demo/combat", "res://demo/squads", "res://demo/common/genre"]:
		for file in DirAccess.get_files_at(dir):
			if not file.ends_with(".gd"):
				continue
			var text := FileAccess.get_file_as_string("%s/%s" % [dir, file])
			for line in text.split("\n"):
				if line.strip_edges().begins_with("#") or line.strip_edges().begins_with("##"):
					continue
				assert_object(pattern.search(line)).override_failure_message("%s/%s reaches a private member: %s" % [dir, file, line]).is_null()
