extends GdUnitTestSuite
## #403: the developer console. DevConsole (registry, parser, completion, history, bindings, the log and
## CONSOLE_COMMAND), the framework commands of DevConsoleCommands over real modules, the overlay's input,
## and that a release build has no console unless the project setting turns it on.

var channel: EventChannel
var events: Array[GameEvent] = []
## Every console a test made: released after it, since handlers capture their console (a reference cycle).
var consoles: Array[DevConsole] = []


class Host2D extends Node2D:
	var entity_id: int = EntityId.INVALID
	var team := 0


## A clock as a game with its own fixed tick implements it.
class Clock extends RefCounted:
	var scale := 1.0
	var paused := false
	var ticks := 0

	func set_time_scale(value: float) -> void:
		scale = value

	func get_time_scale() -> float:
		return scale

	func set_paused(value: bool) -> void:
		paused = value

	func is_paused() -> bool:
		return paused

	func advance_ticks(count: int) -> void:
		ticks += count


func before_test() -> void:
	events.clear()
	channel = EventChannel.new()
	channel.warn_without_listeners = false
	channel.subscribe(func(event: GameEvent) -> void: events.append(event))


func after_test() -> void:
	for console in consoles:
		console.release()
	consoles.clear()


func _console() -> DevConsole:
	var console := DevConsole.new()
	consoles.append(console)
	console.enabled = true
	console.print_to_output = false
	console.events = channel
	return console


func test_a_registered_command_runs_and_every_line_is_logged_and_sent() -> void:
	var console := _console()
	var seen: Array = []
	assert_bool(console.register(&"echo", func(args: PackedStringArray) -> Variant:
		seen.append(args)
		return " ".join(args))).is_true()
	assert_bool(console.register(&"echo", func(_args: PackedStringArray) -> Variant: return "")).is_false()
	var result := console.execute("echo hello \"big world\"")
	assert_bool(result["ok"]).is_true()
	assert_str(result["output"]).is_equal("hello big world")
	assert_array(seen).is_equal([PackedStringArray(["hello", "big world"])])
	var failed := console.execute("nope 1")
	assert_bool(failed["ok"]).is_false()
	assert_array(Array(console.get_log())).is_equal(["> echo hello \"big world\"", "hello big world", "> nope 1",
		"error: unknown command 'nope' (try help)"])
	# One CONSOLE_COMMAND per line, the failed one too, and each passes GameEvent validation.
	assert_int(events.size()).is_equal(2)
	assert_str(events[0].name).is_equal(GameEvents.CONSOLE_COMMAND)
	assert_dict(events[0].payload).is_equal({"line": "echo hello \"big world\"", "command": "echo",
		"args": ["hello", "big world"], "ok": true, "output": "hello big world"})
	assert_bool(events[1].payload["ok"]).is_false()
	assert_str(events[0].validate()).is_empty()
	assert_str(GameEvent.create(GameEvents.CONSOLE_COMMAND).validate()).is_not_empty()
	assert_bool(GameEvents.CONSOLE_COMMAND in GameEvents.DOMAINS[&"debug"]).is_true()


func test_tab_completes_commands_and_arguments() -> void:
	var console := _console()
	var economy := EconomyModule.new()
	DevConsoleCommands.register_economy(console, economy, PackedStringArray(["gold", "wood"]))
	DevConsoleCommands.register_cooldowns(console, func(_on: bool) -> void: pass)
	assert_str(console.complete("gi")).is_equal("give ")
	assert_str(console.complete("give g")).is_equal("give gold ")
	assert_array(Array(console.completions("give "))).is_equal(["gold", "wood"])
	assert_str(console.complete("cooldowns o")).is_equal("cooldowns o")
	assert_array(Array(console.completions("cooldowns o"))).is_equal(["off", "on"])
	# Several commands share "b": the word grows to their common prefix.
	assert_str(console.complete("b")).is_equal("bind")
	assert_str(console.complete("zzz")).is_equal("zzz")


func test_history_walks_back_and_forward() -> void:
	var console := _console()
	console.execute("help")
	console.execute("team 1")
	console.execute("team 1")
	assert_array(Array(console.history())).is_equal(["help", "team 1"])
	assert_str(console.history_previous()).is_equal("team 1")
	assert_str(console.history_previous()).is_equal("help")
	assert_str(console.history_previous()).is_equal("help")
	assert_str(console.history_next()).is_equal("team 1")
	assert_str(console.history_next()).is_equal("")


func test_a_bound_key_runs_its_command() -> void:
	var console := _console()
	var runs := [0]
	console.register(&"ping", func(_args: PackedStringArray) -> Variant:
		runs[0] += 1
		return "pong")
	assert_bool(console.execute("bind F5 ping")["ok"]).is_true()
	assert_str(console.binding_of(KEY_F5)).is_equal("ping")
	assert_bool(console.run_binding(KEY_F5)).is_true()
	assert_bool(console.run_binding(KEY_F5)).is_true()
	assert_int(runs[0]).is_equal(2)
	assert_bool(console.execute("bind NotAKey ping")["ok"]).is_false()
	assert_bool(console.execute("unbind F5")["ok"]).is_true()
	assert_bool(console.run_binding(KEY_F5)).is_false()


func test_team_switches_the_local_team_and_defaults_team_arguments() -> void:
	var console := _console()
	var switched: Array[int] = []
	console.local_team_changed.connect(func(team: int) -> void: switched.append(team))
	assert_bool(console.execute("team 2")["ok"]).is_true()
	assert_int(console.local_team).is_equal(2)
	assert_array(switched).is_equal([2])
	assert_bool(console.execute("team -1")["ok"]).is_false()
	assert_int(console.local_team).is_equal(2)
	assert_int(console.team_arg(PackedStringArray(), 0)).is_equal(2)


## The acceptance check for release exports: no debug build, no console, unless the project opts in.
func test_a_release_build_has_no_console_unless_the_project_setting_enables_it() -> void:
	var setting := DevConsole.SETTING_IN_RELEASE
	var had := ProjectSettings.has_setting(setting)
	var before: Variant = ProjectSettings.get_setting(setting, false)
	# The shipped project leaves the setting off.
	assert_bool(bool(before)).is_false()
	assert_bool(DevConsole.is_available_for(true)).is_true()
	assert_bool(DevConsole.is_available_for(false)).is_false()
	ProjectSettings.set_setting(setting, true)
	assert_bool(DevConsole.is_available_for(false)).is_true()
	ProjectSettings.set_setting(setting, before if had else null)
	assert_bool(DevConsole.is_available_for(false)).is_false()


func test_an_unavailable_overlay_builds_nothing_and_refuses_every_line() -> void:
	var overlay: DevConsoleOverlay = auto_free(DevConsoleOverlay.new())
	overlay.available = false
	overlay.console.print_to_output = false
	var runs := [0]
	overlay.console.register(&"ping", func(_args: PackedStringArray) -> Variant:
		runs[0] += 1
		return "pong")
	overlay.console.bind(KEY_F5, "ping")
	add_child(overlay)
	assert_int(overlay.get_child_count()).is_equal(0)
	assert_bool(overlay.is_processing_input()).is_false()
	overlay.toggle()
	assert_bool(overlay.is_open()).is_false()
	assert_bool(overlay.console.execute("ping")["ok"]).is_false()
	overlay.console.run_binding(KEY_F5)
	assert_int(runs[0]).is_equal(0)


func test_the_overlay_toggles_completes_and_runs_lines() -> void:
	var overlay: DevConsoleOverlay = auto_free(DevConsoleOverlay.new())
	overlay.available = true
	overlay.events = channel
	overlay.console.print_to_output = false
	add_child(overlay)
	assert_bool(overlay.is_open()).is_false()
	overlay._input(_key(overlay.toggle_key))
	assert_bool(overlay.is_open()).is_true()
	overlay.set_input_text("he")
	overlay._input(_key(KEY_TAB))
	assert_str(overlay.get_input_text()).is_equal("help ")
	overlay.set_input_text("team 3")
	overlay.submit()
	assert_str(overlay.get_input_text()).is_empty()
	assert_int(overlay.console.local_team).is_equal(3)
	assert_str(overlay.get_shown_text()).contains("> team 3")
	assert_int(events.size()).is_equal(1)
	overlay._input(_key(KEY_UP))
	assert_str(overlay.get_input_text()).is_equal("team 3")
	overlay._input(_key(KEY_ESCAPE))
	assert_bool(overlay.is_open()).is_false()
	# Closed, a bound key runs its line.
	overlay.console.bind(KEY_F6, "team 4")
	overlay._input(_key(KEY_F6))
	assert_int(overlay.console.local_team).is_equal(4)


## #506: the newest line of the log is on screen, not only in get_shown_text(), with more lines than fit,
## a large font and an answer that wraps.
func test_the_newest_log_line_is_on_screen() -> void:
	var overlay: DevConsoleOverlay = auto_free(DevConsoleOverlay.new())
	overlay.available = true
	overlay.console.print_to_output = false
	add_child(overlay)
	overlay.open()
	for size in [16, 40]:
		overlay._output.add_theme_font_size_override(&"normal_font_size", size)
		overlay.console.execute("help")
		for i in 20:
			overlay.console.write("line %d" % i)
		overlay.console.write("long answer ".repeat(60).strip_edges())
		overlay.console.write("the newest line")
		await await_idle_frame()
		await await_idle_frame()
		var output: Control = overlay._output
		assert_str(overlay.get_shown_text()).ends_with("the newest line")
		var line := output.get_theme_font(&"normal_font").get_height(size)
		# visible_lines lines of the font fit.
		assert_float(output.size.y).is_greater_equal(overlay.visible_lines * line)
		assert_bool(_last_line_on_screen(output, line)).is_true()


## Whether the last line of a log control is drawn inside it: a RichTextLabel scrolled to the bottom with its
## last paragraph in view, or a Label (the log before #506) that clips none of its last lines.
func _last_line_on_screen(output: Control, line_height: float) -> bool:
	if output is Label:
		var label := output as Label
		return label.lines_skipped + label.get_visible_line_count() >= label.get_line_count()
	var text := output as RichTextLabel
	if text == null or text.get_content_height() <= text.size.y:
		return false # the test fills more than fits, so a log that does not overflow is not showing it all
	var scroll := text.get_v_scroll_bar()
	var top := text.get_paragraph_offset(text.get_paragraph_count() - 1)
	return scroll.value + scroll.page >= scroll.max_value - 1.0 and top >= scroll.value \
			and top + line_height <= scroll.value + text.size.y + 1.0


## #505: the toggle key is a position. On a Brazilian ABNT2 keyboard the key left of 1 has the keycode of
## an apostrophe, and on a German one it is a dead circumflex; both have the physical keycode KEY_QUOTELEFT.
func test_the_toggle_key_is_matched_by_its_physical_key_on_any_layout() -> void:
	var overlay: DevConsoleOverlay = auto_free(DevConsoleOverlay.new())
	overlay.available = true
	overlay.console.print_to_output = false
	add_child(overlay)
	assert_int(overlay.toggle_key).is_equal(KEY_QUOTELEFT)
	# ABNT2: keycode apostrophe, physical backquote position.
	overlay._input(_layout_key(KEY_APOSTROPHE, KEY_QUOTELEFT, "'".unicode_at(0)))
	assert_bool(overlay.is_open()).is_true()
	# The apostrophe arrives in the line anyway (as IME text); it is dropped, the next key's text kept.
	overlay._line.insert_text_at_caret("'h")
	await await_idle_frame()
	assert_str(overlay.get_input_text()).is_equal("h")
	# Only the first text after opening is guarded.
	overlay._line.insert_text_at_caret("'")
	await await_idle_frame()
	assert_str(overlay.get_input_text()).is_equal("h'")
	overlay._input(_layout_key(KEY_APOSTROPHE, KEY_QUOTELEFT, "'".unicode_at(0)))
	assert_bool(overlay.is_open()).is_false()
	# A key whose keycode is the backquote elsewhere on the keyboard does not toggle.
	overlay._input(_layout_key(KEY_QUOTELEFT, KEY_BRACKETRIGHT, "`".unicode_at(0)))
	assert_bool(overlay.is_open()).is_false()
	# German: a dead circumflex types nothing itself; its character comes with the next key.
	overlay.set_input_text("")
	var dead := _layout_key(KEY_NONE, KEY_QUOTELEFT, 0)
	dead.key_label = KEY_ASCIICIRCUM
	overlay._input(dead)
	assert_bool(overlay.is_open()).is_true()
	overlay._line.insert_text_at_caret("^h")
	await await_idle_frame()
	assert_str(overlay.get_input_text()).is_equal("h")
	assert_int(overlay._line.caret_column).is_equal(1)
	# A composed character is the player's own and stays.
	overlay.close()
	overlay._input(dead)
	overlay._line.insert_text_at_caret("ê")
	await await_idle_frame()
	assert_str(overlay.get_input_text()).is_equal("hê")


func test_give_deposits_and_takes_through_the_team_stock() -> void:
	var console := _console()
	var economy := EconomyModule.new()
	var stock: int = economy.create_team_stock(0, -1)
	economy.create_team_stock(1, -1)
	var changes: Array = []
	economy.stock_changed.connect(func(s: int, type: String, amount: int, delta: int) -> void: changes.append([s, type, amount, delta]))
	DevConsoleCommands.register_economy(console, economy)
	assert_bool(console.execute("give gold 1000")["ok"]).is_true()
	assert_int(economy.stock_amount(stock, "gold")).is_equal(1000)
	assert_bool(console.execute("give gold -300")["ok"]).is_true()
	assert_int(economy.stock_amount(stock, "gold")).is_equal(700)
	assert_array(changes).is_equal([[stock, "gold", 1000, 1000], [stock, "gold", 700, -300]])
	assert_bool(console.execute("give wood 5 1")["ok"]).is_true()
	assert_int(economy.stock_amount(economy.stock_of_team(1), "wood")).is_equal(5)
	assert_bool(console.execute("give gold 5 7")["ok"]).is_false()
	assert_bool(console.execute("give gold lots")["ok"]).is_false()


func test_pop_sets_the_capacity_over_the_teams_own_providers() -> void:
	var console := _console()
	var population := PopulationModule.new()
	population.add(EntityId.pack(1, 1), 0, 4, 0)
	DevConsoleCommands.register_population(console, population)
	assert_bool(console.execute("pop 20")["ok"]).is_true()
	assert_int(population.capacity(0)).is_equal(20)
	assert_bool(console.execute("pop 10")["ok"]).is_true()
	assert_int(population.capacity(0)).is_equal(10)
	assert_bool(console.execute("pop 4")["ok"]).is_true()
	assert_int(population.capacity(0)).is_equal(4)
	assert_bool(console.execute("pop 2")["ok"]).is_false()
	assert_int(population.capacity(0)).is_equal(4)
	assert_bool(console.execute("pop 6 1")["ok"]).is_true()
	assert_int(population.capacity(1)).is_equal(6)


func test_spawn_asks_the_game_for_each_unit_at_the_cursor() -> void:
	var console := _console()
	var catalog := Catalog.new()
	var entry := CatalogEntry.new()
	entry.id = &"footman"
	catalog.entries = [entry] as Array[CatalogEntry]
	var made: Array = []
	var spawner := func(e: CatalogEntry, team: int, at: Vector2) -> Object:
		made.append([e.id, team, at])
		return e
	var cursor := [Vector2(3, 4)]
	DevConsoleCommands.register_spawn(console, catalog, spawner, func() -> Vector2: return cursor[0])
	assert_str(console.complete("spawn f")).is_equal("spawn footman ")
	assert_bool(console.execute("spawn footman 1 2")["ok"]).is_true()
	assert_array(made).is_equal([[&"footman", 1, Vector2(3, 4)], [&"footman", 1, Vector2(3, 4)]])
	assert_bool(console.execute("spawn knight")["ok"]).is_false()
	cursor[0] = Vector2.INF
	assert_bool(console.execute("spawn footman")["ok"]).is_false()
	assert_int(made.size()).is_equal(2)


func test_damage_and_kill_hit_the_selection_through_damageable_component() -> void:
	var console := _console()
	var combat := EventChannel.new()
	combat.warn_without_listeners = false
	var hits: Array[StringName] = []
	combat.subscribe(func(event: GameEvent) -> void: hits.append(event.name))
	var host: Host2D = auto_free(Host2D.new())
	host.entity_id = EntityId.pack(40, 1)
	var components := Node.new()
	components.name = "Components"
	host.add_child(components)
	var damageable := DamageableComponent.new()
	damageable.max_health = 100
	damageable.event_channel = combat
	components.add_child(damageable)
	damageable.owner = host
	add_child(host)
	var selected: Array[int] = [host.entity_id]
	DevConsoleCommands.register_combat(console, func() -> Array[int]: return selected,
		func(id: int) -> Object: return host if id == host.entity_id else null)
	assert_bool(console.execute("damage 30")["ok"]).is_true()
	assert_int(damageable.current_health).is_equal(70)
	assert_bool(console.execute("kill")["ok"]).is_true()
	assert_bool(damageable.is_alive()).is_false()
	assert_array(hits).is_equal([GameEvents.DAMAGE_APPLIED, GameEvents.DAMAGE_APPLIED, GameEvents.ENTITY_DESTROYED])
	assert_bool(console.execute("kill")["ok"]).is_false()
	selected.clear()
	assert_bool(console.execute("damage 5")["ok"]).is_false()


func test_reveal_and_fog_switch_the_observing_teams_fog() -> void:
	var console := _console()
	var vision := VisionManager.new()
	vision.fog_size = Vector2i(8, 4)
	vision.auto_step = false
	add_child(auto_free(vision))
	DevConsoleCommands.register_vision(console, vision)
	assert_bool(console.execute("reveal")["ok"]).is_true()
	assert_bool(vision.reveal_fog).is_true()
	assert_int(Array(vision.get_fog_image().get_data()).count(255)).is_equal(8 * 4)
	assert_bool(console.execute("fog on 1")["ok"]).is_true()
	assert_bool(vision.reveal_fog).is_false()
	assert_int(vision.observing_team).is_equal(1)
	assert_bool(console.execute("fog maybe")["ok"]).is_false()
	console.execute("team 0")
	assert_int(vision.observing_team).is_equal(0)


func test_speed_pause_and_step_drive_the_simulation_driver() -> void:
	var console := _console()
	var driver: SimulationDriver = auto_free(SimulationDriver.new())
	var stepped: Array = []
	driver.stepped.connect(func(tick: int, steps: int, _dropped: int) -> void: stepped.append([tick, steps]))
	assert_bool(DevConsoleCommands.register_time(console, driver)).is_true()
	var step := driver.get_step_seconds()
	assert_bool(console.execute("speed 4")["ok"]).is_true()
	driver._process(step + 0.0001)
	assert_int(driver.get_tick()).is_equal(4)
	assert_bool(console.execute("speed 0")["ok"]).is_false()
	assert_bool(console.execute("pause")["ok"]).is_true()
	driver._process(step * 2.0)
	assert_int(driver.get_tick()).is_equal(4)
	assert_bool(console.execute("step 3")["ok"]).is_true()
	assert_int(driver.get_tick()).is_equal(7)
	assert_array(stepped).is_equal([[4, 4], [7, 3]])
	assert_bool(console.execute("pause")["ok"]).is_true()
	assert_bool(driver.is_paused()).is_false()


func test_time_commands_take_any_clock_and_refuse_an_incomplete_one() -> void:
	var console := _console()
	var clock := Clock.new()
	assert_bool(DevConsoleCommands.register_time(console, clock)).is_true()
	console.execute("speed 2.5")
	console.execute("pause")
	console.execute("step")
	assert_float(clock.scale).is_equal(2.5)
	assert_bool(clock.paused).is_true()
	assert_int(clock.ticks).is_equal(1)
	var other := _console()
	assert_error(func() -> void: DevConsoleCommands.register_time(other, RefCounted.new())) \
		.is_push_error("DevConsoleCommands.register_time: the clock needs set_time_scale()")
	assert_bool(other.has_command(&"speed")).is_false()


func test_finish_completes_the_item_in_progress() -> void:
	var console := _console()
	var production := ProductionComponent.new()
	var holder: Node = auto_free(_Holder.new())
	holder.add_child(production)
	production.owner = holder
	add_child(holder)
	production.set_physics_process(false)
	var completed := [0]
	production.production_completed.connect(func(_s: PackedScene, _e: Vector2, _r: Dictionary) -> void: completed[0] += 1)
	DevConsoleCommands.register_finish(console, func() -> Array: return [production])
	assert_bool(console.execute("finish")["ok"]).is_false()
	production.request(PackedScene.new(), 30.0)
	production.request(PackedScene.new(), 30.0)
	production.advance(1.0)
	assert_bool(console.execute("finish")["ok"]).is_true()
	assert_int(completed[0]).is_equal(1)
	# The next item starts from zero.
	assert_int(production.get_count()).is_equal(1)
	assert_float(production.get_progress()).is_less(0.01)


func test_cooldowns_calls_the_games_switch() -> void:
	var console := _console()
	var states: Array[bool] = []
	DevConsoleCommands.register_cooldowns(console, func(on: bool) -> void: states.append(on))
	console.execute("cooldowns off")
	console.execute("cooldowns on")
	assert_bool(console.execute("cooldowns")["ok"]).is_false()
	assert_array(states).is_equal([false, true])


func test_release_drops_commands_bindings_and_connections() -> void:
	var console := _console()
	var vision := VisionManager.new()
	vision.auto_step = false
	add_child(auto_free(vision))
	DevConsoleCommands.register_vision(console, vision)
	console.bind(KEY_F5, "reveal")
	assert_int(console.local_team_changed.get_connections().size()).is_equal(1)
	console.release()
	assert_bool(console.has_command(&"reveal")).is_false()
	assert_str(console.binding_of(KEY_F5)).is_empty()
	assert_int(console.local_team_changed.get_connections().size()).is_equal(0)
	assert_bool(console.execute("help")["ok"]).is_false()


class _Holder extends Node:
	var entity_id: int = EntityId.pack(41, 1)


func _layout_key(keycode: Key, physical: Key, unicode: int) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = physical
	event.unicode = unicode
	event.pressed = true
	return event


func _key(keycode: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	return event
