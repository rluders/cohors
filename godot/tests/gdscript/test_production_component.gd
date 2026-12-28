extends GdUnitTestSuite
## M6-05: ProductionComponent, the Node path of the production module (C-18, E-06). The queue rules
## are covered in C# (ProductionQueueTest); here the Node wrapper, its signals, and its events.
## #344: the rally point (point, entity, cleared) and the exit cell the completion carries.
## #397: the authored rally_offset becomes the rally point in _ready.
## #504: the exit search tells the world which scene the exit is for (query_exit).

const STEP := 1.0 / 30.0

var scene_a: PackedScene
var scene_b: PackedScene
var trail: Array[StringName] = []


class Host extends Node:
	var entity_id: int = EntityId.pack(5, 1)


class Host2D extends Node2D:
	var entity_id: int = EntityId.pack(6, 1)
	var team := 0


## A placement adapter over unit cells (centre inside the outline covers the cell); counts queries.
class CellWorld extends RefCounted:
	var blocked := {}
	var queries := 0

	func query(outline: PackedVector2Array) -> int:
		queries += 1
		var lo := outline[0]
		var hi := outline[0]
		for p in outline:
			lo = lo.min(p)
			hi = hi.max(p)
		for x in range(floori(lo.x), ceili(hi.x)):
			for y in range(floori(lo.y), ceili(hi.y)):
				if Geometry2D.is_point_in_polygon(Vector2(x + 0.5, y + 0.5), outline) and blocked.has(Vector2i(x, y)):
					return 2
		return 0

	func block_cell(cell: Vector2i) -> void:
		blocked[cell] = true

	func is_free(point: Vector2) -> bool:
		return not blocked.has(Vector2i(floori(point.x), floori(point.y)))


## A world whose cells are blocked for one scene only (a ground unit; an aircraft passes), through
## query_exit(); records the scene of every query. query() would block nothing.
class SceneWorld extends CellWorld:
	var ground: PackedScene
	var seen: Array = []

	func query_exit(outline: PackedVector2Array, scene: PackedScene) -> int:
		seen.append(scene)
		return query(outline) if scene == ground else 0


func before_test() -> void:
	scene_a = PackedScene.new()
	scene_b = PackedScene.new()
	trail.clear()


func _make(max_size: int = 5, refund: float = 0.0, channel: EventChannel = null) -> ProductionComponent:
	var host: Host = auto_free(Host.new())
	var production := ProductionComponent.new()
	production.max_queue_size = max_size
	production.cancel_refund_fraction = refund
	production.channel = channel
	host.add_child(production)
	production.owner = host
	add_child(host)
	production.set_physics_process(false)
	production.production_queued.connect(func(_s: PackedScene, _i: int) -> void: trail.append(&"queued"))
	production.production_started.connect(func(_s: PackedScene) -> void: trail.append(&"started"))
	production.production_progress.connect(func(_s: PackedScene, _p: float) -> void: trail.append(&"progress"))
	production.production_completed.connect(func(_s: PackedScene, _e: Vector2, _r: Dictionary) -> void: trail.append(&"completed"))
	return production


## A producer at `at` (2x2 footprint, unit cells) on a 2D host.
func _make_2d(at: Vector2, world: Object = null) -> ProductionComponent:
	var host: Host2D = auto_free(Host2D.new())
	host.position = at
	var production := ProductionComponent.new()
	production.footprint_size = Vector2(2, 2)
	production.exit_cell_size = 1.0
	production.placement_world = world
	host.add_child(production)
	production.owner = host
	add_child(host)
	production.set_physics_process(false)
	return production


func test_item_completes_after_its_own_duration_and_each_event_fires_once() -> void:
	var production := _make()
	assert_bool(production.request(scene_a, 1.0)).is_true()
	for i in 29:
		production.advance(STEP)
	assert_array(trail).not_contains([&"completed"])
	production.advance(STEP)
	assert_int(trail.count(&"queued")).is_equal(1)
	assert_int(trail.count(&"started")).is_equal(1)
	assert_int(trail.count(&"completed")).is_equal(1)
	assert_bool(production.is_empty()).is_true()


func test_completion_hands_over_the_scene_without_spawning_it() -> void:
	var production := _make()
	var done: Array[PackedScene] = []
	production.production_completed.connect(func(s: PackedScene, _e: Vector2, _r: Dictionary) -> void: done.append(s))
	var children_before := production.get_child_count() + production.owner.get_child_count()
	production.request(scene_a, 0.5)
	production.advance(1.0)
	assert_array(done).contains_exactly([scene_a])
	assert_int(production.get_child_count() + production.owner.get_child_count()).is_equal(children_before)


func test_order_is_preserved_and_durations_differ_per_item() -> void:
	var production := _make()
	var done: Array[PackedScene] = []
	production.production_completed.connect(func(s: PackedScene, _e: Vector2, _r: Dictionary) -> void: done.append(s))
	production.request(scene_a, 1.0)
	production.request(scene_b, 0.5)
	assert_object(production.get_scene(0)).is_same(scene_a)
	production.advance(1.0)
	assert_array(done).contains_exactly([scene_a])
	production.advance(0.5)
	assert_array(done).contains_exactly([scene_a, scene_b])


func test_full_queue_rejects_with_a_warning() -> void:
	var production := _make(1)
	assert_bool(production.request(scene_a, 1.0)).is_true()
	assert_bool(production.request(scene_b, 1.0)).is_false()
	assert_int(production.get_count()).is_equal(1)
	assert_bool(production.is_full()).is_true()


func test_cancel_refunds_nothing_by_default_and_the_fraction_when_set() -> void:
	var plain := _make()
	plain.request(scene_a, 1.0, 100)
	assert_int(plain.cancel()).is_equal(0)
	assert_int(plain.cancel()).is_equal(-1)
	var refunding := _make(5, 0.5)
	refunding.request(scene_a, 1.0, 100)
	assert_int(refunding.cancel()).is_equal(50)


func test_progress_is_reported_and_never_exceeds_one() -> void:
	var production := _make()
	var seen: Array[float] = []
	production.production_progress.connect(func(_s: PackedScene, p: float) -> void: seen.append(p))
	production.request(scene_a, 1.0)
	for i in 40:
		production.advance(STEP)
	assert_float(seen.back()).is_equal(1.0)
	for i in range(1, seen.size()):
		assert_bool(seen[i] > seen[i - 1] and seen[i] <= 1.0).is_true()


func test_events_reach_the_channel_with_the_building_as_subject() -> void:
	var channel := EventChannel.new()
	channel.warn_without_listeners = false
	var events: Array[GameEvent] = []
	channel.subscribe(func(e: GameEvent) -> void: events.append(e))
	var production := _make(5, 0.0, channel)
	production.request(scene_a, 0.5)
	production.advance(0.5)
	var names := events.map(func(e: GameEvent) -> StringName: return e.name)
	assert_array(names).contains_exactly([GameEvents.PRODUCTION_QUEUED, GameEvents.PRODUCTION_STARTED,
		GameEvents.PRODUCTION_PROGRESS, GameEvents.PRODUCTION_COMPLETED])
	assert_int(events[0].subject).is_equal(EntityId.pack(5, 1))
	assert_object(events[3].payload["scene"]).is_same(scene_a)


func test_simulation_ticks_advance_it_by_the_fixed_step() -> void:
	var production := _make()
	var driver: Node = auto_free(load("res://addons/cohors/dotnet/Simulation/Hosting/SimulationDriver.cs").new())
	add_child(driver)
	production.follow_simulation(driver)
	production.request(scene_a, 3.0 / float(driver.TickRate))
	driver.emit_signal(&"stepped", 1, 2, 0)
	assert_bool(production.is_empty()).is_false()
	driver.emit_signal(&"stepped", 3, 1, 0)
	assert_bool(production.is_empty()).is_true()
	assert_int(trail.count(&"completed")).is_equal(1)


func _population() -> RefCounted:
	return load("res://addons/cohors/dotnet/Economy/PopulationModule.cs").new()


func test_population_blocks_the_start_and_resumes_when_a_provider_is_built() -> void:
	var population := _population()
	var changes: Array = []
	population.population_changed.connect(func(team: int, used: int, capacity: int) -> void: changes.append([team, used, capacity]))
	var channel := EventChannel.new()
	channel.warn_without_listeners = false
	var names: Array[StringName] = []
	channel.subscribe(func(e: GameEvent) -> void: names.append(e.name))
	var production := _make(5, 0.0, channel)
	production.production_blocked.connect(func(_s: PackedScene) -> void: trail.append(&"blocked"))
	production.use_population(population, 0)
	# Queued, not refused: nothing provides population yet.
	assert_bool(production.request(scene_a, 1.0, 0, 2)).is_true()
	assert_bool(production.is_population_blocked()).is_true()
	assert_bool(production.is_producing()).is_false()
	production.advance(1.0)
	assert_float(production.get_progress()).is_equal(0.0)
	assert_array(trail).is_equal([&"queued", &"blocked"])
	# A house completes construction: the next advance starts the unit.
	assert_bool(population.add(EntityId.pack(40, 1), 0, 5, 0)).is_true()
	production.advance(STEP)
	assert_bool(production.is_producing()).is_true()
	assert_int(population.used(0)).is_equal(2)
	assert_int(population.reserved(0)).is_equal(2)
	assert_array(names.slice(0, 3)).is_equal([GameEvents.PRODUCTION_QUEUED, GameEvents.PRODUCTION_BLOCKED, GameEvents.PRODUCTION_STARTED])
	assert_array(changes).is_equal([[0, 0, 5], [0, 2, 5]])


func test_population_cancel_and_freeing_release_and_teams_are_apart() -> void:
	var population := _population()
	population.add(EntityId.pack(40, 1), 0, 2, 0)
	population.add(EntityId.pack(41, 1), 1, 2, 0)
	var a := _make()
	var b := _make()
	a.use_population(population, 0)
	b.use_population(population, 1)
	a.request(scene_a, 1.0, 0, 2)
	b.request(scene_b, 1.0, 0, 1)
	b.request(scene_b, 1.0, 0, 1)
	assert_int(population.used(0)).is_equal(2)
	assert_int(population.used(1)).is_equal(1)
	assert_bool(b.is_population_blocked()).is_false()
	assert_int(a.cancel(0)).is_equal(0)
	assert_int(population.used(0)).is_equal(0)
	# Freeing a producer gives back what its item in progress held.
	b.free()
	assert_int(population.used(1)).is_equal(0)


## #412 review: a building destroyed while its head item waits for population sends PRODUCTION_CANCELLED
## (index 0, its EntityId as subject) for that item; one destroyed while producing sends none.
func test_freeing_a_held_producer_sends_cancelled_for_its_head_item() -> void:
	var population := _population()
	var channel := EventChannel.new()
	channel.warn_without_listeners = false
	var events: Array[GameEvent] = []
	channel.subscribe(func(e: GameEvent) -> void:
		if e.name == GameEvents.PRODUCTION_CANCELLED:
			events.append(e))
	var held := _make(5, 0.0, channel)
	held.use_population(population, 0)
	held.request(scene_a, 1.0, 0, 2)
	held.request(scene_b, 1.0, 0, 2)
	assert_bool(held.is_population_blocked()).is_true()
	var host: Node = held.get_parent()
	host.free()
	assert_int(events.size()).is_equal(1)
	assert_int(events[0].subject).is_equal(EntityId.pack(5, 1))
	assert_int(events[0].payload["index"]).is_equal(0)
	assert_str(events[0].payload["kind"]).is_equal(scene_a.resource_path)
	assert_str(events[0].validate()).is_empty()
	# Producing, not held: freeing it says nothing more (its reservation goes back through the ledger).
	population.add(EntityId.pack(40, 1), 0, 5, 0)
	var producing := _make(5, 0.0, channel)
	producing.use_population(population, 0)
	producing.request(scene_a, 1.0, 0, 2)
	assert_bool(producing.is_producing()).is_true()
	producing.get_parent().free()
	assert_int(events.size()).is_equal(1)
	assert_int(population.used(0)).is_equal(0)


func test_exit_is_the_nearest_free_cell_outside_the_footprint() -> void:
	var world := CellWorld.new()
	var production := _make_2d(Vector2(10, 10), world)
	# No rally: the +Y side first, its cell nearest the middle (ties in ring order: lower x first).
	assert_vector(production.find_exit_position()).is_equal(Vector2(9.5, 11.5))
	# Block the whole +Y side of ring 1: the exit moves to the next nearest free cell, never a blocked one.
	for x in range(8, 12):
		world.block_cell(Vector2i(x, 11))
	var exit := production.find_exit_position()
	assert_bool(world.is_free(exit)).is_true()
	assert_bool(Rect2(9, 9, 2, 2).has_point(exit)).override_failure_message("exit inside the footprint").is_false()
	assert_vector(exit).is_equal(Vector2(8.5, 10.5))


func test_exit_faces_the_rally_point_and_skips_to_the_next_ring() -> void:
	var world := CellWorld.new()
	var production := _make_2d(Vector2(10, 10), world)
	production.set_rally_point(Vector2(30, 10))
	assert_vector(production.find_exit_position()).is_equal(Vector2(11.5, 9.5))
	# Fill ring 1 entirely: the exit is on ring 2, still on the rally side.
	for x in range(8, 12):
		for y in range(8, 12):
			if x in [8, 11] or y in [8, 11]:
				world.block_cell(Vector2i(x, y))
	assert_vector(production.find_exit_position()).is_equal(Vector2(12.5, 9.5))


func test_no_free_cell_gives_inf_and_no_world_counts_every_cell_free() -> void:
	var world := CellWorld.new()
	var production := _make_2d(Vector2(10, 10), world)
	production.exit_search_rings = 2
	for x in range(5, 16):
		for y in range(5, 16):
			world.block_cell(Vector2i(x, y))
	assert_vector(production.find_exit_position()).is_equal(Vector2.INF)
	var open := _make_2d(Vector2(0, 0))
	assert_vector(open.find_exit_position()).is_equal(Vector2(-0.5, 1.5))


func test_exit_search_is_for_the_finished_item_not_the_next_one() -> void:
	var world := SceneWorld.new()
	world.ground = scene_a
	for x in range(8, 12):
		world.block_cell(Vector2i(x, 11))
	var production := _make_2d(Vector2(10, 10), world)
	var exits: Array[Vector2] = []
	var scenes: Array[PackedScene] = []
	production.production_completed.connect(func(s: PackedScene, e: Vector2, _r: Dictionary) -> void:
		scenes.append(s)
		exits.append(e))
	production.request(scene_a, 0.5)
	production.request(scene_b, 0.5)
	production.advance(0.5)
	# The ground unit's exit skips the blocked +Y side, although the aircraft is next in the queue.
	assert_array(scenes).contains_exactly([scene_a])
	assert_vector(exits[0]).is_equal(Vector2(8.5, 10.5))
	assert_bool(world.seen.all(func(s: PackedScene) -> bool: return s == scene_a)).is_true()
	# The last item: the queue is empty during its search, the world still knows the scene.
	world.seen.clear()
	production.advance(0.5)
	assert_array(scenes).contains_exactly([scene_a, scene_b])
	assert_vector(exits[1]).is_equal(Vector2(9.5, 11.5))
	assert_array(world.seen).contains_exactly([scene_b])


func test_single_item_exit_is_asked_for_its_scene_and_query_alone_still_works() -> void:
	var world := SceneWorld.new()
	world.ground = scene_a
	world.block_cell(Vector2i(9, 11))
	var production := _make_2d(Vector2(10, 10), world)
	var exits: Array[Vector2] = []
	production.production_completed.connect(func(_s: PackedScene, e: Vector2, _r: Dictionary) -> void: exits.append(e))
	production.request(scene_a, 0.5)
	production.advance(0.5)
	assert_array(world.seen).contains_exactly([scene_a, scene_a])
	assert_vector(exits[0]).is_equal(Vector2(10.5, 11.5))
	# find_exit_position(scene) passes it on; without one the world gets null.
	world.seen.clear()
	assert_vector(production.find_exit_position(scene_b)).is_equal(Vector2(9.5, 11.5))
	assert_vector(production.find_exit_position()).is_equal(Vector2(9.5, 11.5))
	assert_array(world.seen).contains_exactly([scene_b, null])
	# A world with only query(): asked as before, for any scene.
	var plain := CellWorld.new()
	plain.block_cell(Vector2i(9, 11))
	var old := _make_2d(Vector2(10, 10), plain)
	old.request(scene_b, 0.5)
	var plain_exits: Array[Vector2] = []
	old.production_completed.connect(func(_s: PackedScene, e: Vector2, _r: Dictionary) -> void: plain_exits.append(e))
	old.advance(0.5)
	assert_vector(plain_exits[0]).is_equal(Vector2(10.5, 11.5))
	assert_int(plain.queries).is_equal(2)


func test_rally_offset_sets_the_rally_point_when_ready() -> void:
	var host: Host2D = auto_free(Host2D.new())
	host.position = Vector2(10, 10)
	var production := ProductionComponent.new()
	production.rally_offset = Vector2(4, -2)
	host.add_child(production)
	production.owner = host
	add_child(host)
	assert_str(production.get_rally()["kind"]).is_equal(String(ProductionComponent.RALLY_POINT))
	assert_vector(production.get_rally()["position"]).is_equal(Vector2(14, 8))
	# Without an offset there is no rally, as before.
	assert_bool(_make_2d(Vector2(10, 10)).has_rally()).is_false()


# #475 review: a building placed after add_child() rallies next to where it stands, not next to the
# origin; a rally the game sets replaces the authored one and stays put.
func test_the_authored_rally_follows_a_building_placed_after_entering_the_tree() -> void:
	var host: Host2D = auto_free(Host2D.new())
	var production := ProductionComponent.new()
	production.rally_offset = Vector2(0, 8)
	host.add_child(production)
	production.owner = host
	add_child(host)
	host.position = Vector2(50, 50)
	assert_vector(production.get_rally()["position"]).is_equal(Vector2(50, 58))
	assert_array(Array(production.rally_route()["waypoints"])).is_equal([Vector2(50, 58)])
	production.set_rally_point(Vector2(3, 4))
	host.position = Vector2(60, 60)
	assert_vector(production.get_rally()["position"]).is_equal(Vector2(3, 4))


func test_completion_carries_the_exit_and_the_rally() -> void:
	var world := CellWorld.new()
	world.block_cell(Vector2i(9, 11))
	var channel := EventChannel.new()
	channel.warn_without_listeners = false
	var events: Array[GameEvent] = []
	channel.subscribe(func(e: GameEvent) -> void: events.append(e))
	var production := _make_2d(Vector2(10, 10), world)
	production.channel = channel
	production.set_rally_point(Vector2(10, 20))
	var done: Array = []
	production.production_completed.connect(func(s: PackedScene, e: Vector2, r: Dictionary) -> void: done.append([s, e, r]))
	production.request(scene_a, 0.5)
	production.advance(0.5)
	assert_int(done.size()).is_equal(1)
	assert_object(done[0][0]).is_same(scene_a)
	assert_vector(done[0][1]).is_equal(Vector2(10.5, 11.5))
	assert_bool(world.is_free(done[0][1])).is_true()
	assert_dict(done[0][2]).is_equal({"kind": ProductionComponent.RALLY_POINT, "position": Vector2(10, 20), "target": EntityId.INVALID})
	var completed: GameEvent = events.filter(func(e: GameEvent) -> bool: return e.name == GameEvents.PRODUCTION_COMPLETED)[0]
	assert_vector(completed.payload["exit_position"]).is_equal(Vector2(10.5, 11.5))
	assert_str(String(completed.payload["rally"]["kind"])).is_equal("point")
	assert_str(completed.payload["kind"]).is_equal(scene_a.resource_path)


func test_rally_point_entity_and_clear_through_commands() -> void:
	var production := _make_2d(Vector2(0, 0))
	var changes: Array[Dictionary] = []
	production.rally_changed.connect(func(r: Dictionary) -> void: changes.append(r))
	assert_bool(production.has_rally()).is_false()
	assert_dict(production.rally_route()).is_empty()
	# MOVE: a point. 3D targets land on (x, z).
	assert_bool(production.apply_command("move", Vector3(4, 7, -2))).is_true()
	assert_dict(production.get_rally()).is_equal({"kind": ProductionComponent.RALLY_POINT, "position": Vector2(4, -2), "target": EntityId.INVALID})
	# FOLLOW on an entity: an entity rally at where it stands.
	var mine: Host2D = auto_free(Host2D.new())
	mine.position = Vector2(8, 3)
	add_child(mine)
	assert_bool(production.apply_command("follow", mine, {"target_id": mine.entity_id})).is_true()
	assert_dict(production.get_rally()).is_equal({"kind": ProductionComponent.RALLY_ENTITY, "position": Vector2(8, 3), "target": mine.entity_id})
	var route := production.rally_route()
	assert_int(route["id"]).is_equal(production.owner.entity_id)
	assert_vector(route["start"]).is_equal(Vector2.ZERO)
	assert_array(Array(route["waypoints"])).is_equal([Vector2(8, 3)])
	# Not a rally command; an entity command without an id.
	assert_bool(production.apply_command("build", Vector2.ONE)).is_false()
	assert_bool(production.apply_command("attack", mine, {})).is_false()
	# STOP clears it.
	assert_bool(production.apply_command("stop", null)).is_true()
	assert_bool(production.has_rally()).is_false()
	assert_array(changes.map(func(r: Dictionary) -> StringName: return r["kind"])).is_equal(
		[ProductionComponent.RALLY_POINT, ProductionComponent.RALLY_ENTITY, ProductionComponent.RALLY_NONE])


## #444: an item that is not a scene shares the queue, time, progress, population, cancel and events, and
## reports its key on completion instead of production_completed.
func test_an_item_key_goes_through_the_same_queue_and_completes_with_its_key() -> void:
	var channel := EventChannel.new()
	channel.warn_without_listeners = false
	var events: Array[GameEvent] = []
	channel.subscribe(func(e: GameEvent) -> void: events.append(e))
	var production := _make(5, 0.5, channel)
	var done: Array = []
	production.item_completed.connect(func(key: StringName, _paid: Dictionary) -> void: done.append(key))
	var scenes: Array[PackedScene] = []
	production.production_completed.connect(func(s: PackedScene, _e: Vector2, _r: Dictionary) -> void: scenes.append(s))
	var progress: Array[float] = []
	production.production_progress.connect(func(s: PackedScene, p: float) -> void:
		if s == null:
			progress.append(p))

	assert_bool(production.request_item(&"plate_armor", 0.5)).is_true()
	assert_bool(production.request(scene_a, 0.5)).is_true()
	assert_bool(production.request_item(&"", 0.5)).is_false()
	assert_str(String(production.get_item(0))).is_equal("plate_armor")
	assert_object(production.get_scene(0)).is_null()
	assert_str(String(production.get_item(1))).is_empty()
	assert_object(production.get_scene(1)).is_same(scene_a)
	production.advance(0.25)
	assert_float(production.get_progress()).is_equal_approx(0.5, 0.001)
	production.advance(0.25)
	assert_array(done).is_equal([&"plate_armor"])
	assert_array(scenes).is_empty()
	assert_float(progress.back()).is_equal(1.0)
	production.advance(0.5)
	assert_array(scenes).contains_exactly([scene_a])
	assert_array(done).is_equal([&"plate_armor"])
	assert_int(trail.count(&"completed")).is_equal(1)

	var item_completion: GameEvent = events.filter(func(e: GameEvent) -> bool: return e.name == GameEvents.PRODUCTION_COMPLETED)[0]
	assert_str(item_completion.payload["kind"]).is_equal("plate_armor")
	assert_str(String(item_completion.payload["item"])).is_equal("plate_armor")
	assert_object(item_completion.payload["scene"]).is_null()


func test_cancelling_an_item_reports_its_key_and_the_refund() -> void:
	var production := _make(5, 0.5)
	var population := _population()
	population.add(EntityId.pack(40, 1), 0, 2, 0)
	production.use_population(population, 0)
	var cancelled: Array = []
	production.item_cancelled.connect(func(key: StringName, refund: int) -> void: cancelled.append([key, refund]))
	var scene_cancels: Array = []
	production.production_cancelled.connect(func(s: PackedScene, _r: int) -> void: scene_cancels.append(s))
	var done: Array = []
	production.item_completed.connect(func(key: StringName, _paid: Dictionary) -> void: done.append(key))

	assert_bool(production.request_item(&"drills", 1.0, 100, 1)).is_true()
	assert_int(population.used(0)).is_equal(1)
	production.advance(0.5)
	assert_int(production.cancel(0)).is_equal(50)
	assert_array(cancelled).is_equal([[&"drills", 50]])
	assert_array(scene_cancels).is_empty()
	assert_int(population.used(0)).is_equal(0)
	production.advance(2.0)
	assert_array(done).is_empty()
	assert_bool(production.is_empty()).is_true()


## The cancelled item is reported by its key even when the next item's production_started listener resets
## the queue during the cancel.
func test_cancelling_an_item_reports_its_key_when_a_start_listener_resets_the_queue() -> void:
	var production := _make()
	var population := _population()
	population.add(EntityId.pack(40, 1), 0, 2, 0)
	var cancelled: Array = []
	production.item_cancelled.connect(func(key: StringName, refund: int) -> void: cancelled.append([key, refund]))
	var scene_cancels: Array = []
	production.production_cancelled.connect(func(s: PackedScene, _r: int) -> void: scene_cancels.append(s))
	assert_bool(production.request_item(&"drills", 1.0)).is_true()
	assert_bool(production.request(scene_a, 1.0)).is_true()
	production.production_started.connect(func(s: PackedScene) -> void:
		if s == scene_a:
			production.use_population(population, 0))
	assert_int(production.cancel(0)).is_equal(0)
	assert_array(cancelled).is_equal([[&"drills", 0]])
	assert_array(scene_cancels).is_empty()


## #480: with use_economy() an item's charge is taken when it is queued (all or nothing), refunded on cancel
## by the policy (the returned refund is 0), handed over as `paid` on completion, and returned in full when the
## queue is dropped. Without use_economy() nothing is charged and `paid` is empty.
func test_an_item_charged_when_queued_is_refunded_on_cancel_and_completes_as_paid() -> void:
	var production := _make(5, 1.0)
	var economy := EconomyModule.new()
	var stock := economy.create_stock(-1)
	economy.deposit(stock, "gold", 100)
	var done: Array = []
	production.item_completed.connect(func(key: StringName, paid: Dictionary) -> void: done.append([key, paid]))
	var cancelled: Array = []
	production.item_cancelled.connect(func(key: StringName, refund: int) -> void: cancelled.append([key, refund]))

	# Without an economy the charge is not taken.
	assert_bool(production.request_item(&"drills", 0.5, 0, 0, {"gold": 60})).is_true()
	production.advance(0.5)
	assert_array(done).is_equal([[&"drills", {}]])
	assert_int(economy.stock_amount(stock, "gold")).is_equal(100)

	production.use_economy(economy, stock)
	assert_bool(production.request_item(&"drills", 0.5, 0, 0, {"gold": 60})).is_true()
	assert_int(economy.stock_amount(stock, "gold")).is_equal(40)
	assert_bool(production.request_item(&"drills", 0.5, 0, 0, {"gold": 60})).override_failure_message("all or nothing").is_false()
	assert_bool(production.request_item(&"drills", 0.5, 0, 0, {"gold": -1})).is_false()
	assert_bool(production.request_item(&"drills", 0.5, 0, 0, {"gold": 1.5})).is_false()
	assert_int(production.get_count()).is_equal(1)
	assert_int(economy.stock_amount(stock, "gold")).is_equal(40)

	# Cancel: the component refunds the stock; the reported refund is 0.
	assert_int(production.cancel(0)).is_equal(0)
	assert_array(cancelled).is_equal([[&"drills", 0]])
	assert_int(economy.stock_amount(stock, "gold")).is_equal(100)

	# Spending the stock while it runs does not matter: it was paid when queued.
	assert_bool(production.request_item(&"drills", 0.5, 0, 0, {"gold": 60})).is_true()
	economy.withdraw(stock, "gold", 40)
	production.advance(0.5)
	assert_array(done).is_equal([[&"drills", {}], [&"drills", {"gold": 60}]])
	assert_int(economy.stock_amount(stock, "gold")).is_equal(0)

	# A dropped queue gives a charged item its whole cost back.
	economy.deposit(stock, "gold", 60)
	assert_bool(production.request_item(&"drills", 0.5, 0, 0, {"gold": 60})).is_true()
	production.use_population(_population(), 0)
	assert_bool(production.is_empty()).is_true()
	assert_int(economy.stock_amount(stock, "gold")).is_equal(60)
