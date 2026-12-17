extends GdUnitTestSuite
## M5-03: VisionManager drives fog and visibility from the vision backend, with no node per unit.

const MANAGER_SCENE := "res://addons/cohors/features/vision/vision_manager.tscn"

class Unit extends BaseEntity:
	pass

var registry: EntityRegistry
var manager: VisionManager
var channel: EventChannel
var log: Array[GameEvent] = []


func before_test() -> void:
	registry = EntityRegistry.new()
	add_child(registry)
	channel = EventChannel.new()
	channel.warn_without_listeners = false
	channel.subscribe(func(event: GameEvent) -> void: log.append(event))
	manager = load(MANAGER_SCENE).instantiate()
	manager.fog_size = Vector2i(40, 40)
	manager.events = channel
	add_child(manager)
	log.clear()


func after_test() -> void:
	manager.free()
	registry.free()


func _unit(team: int, at: Vector3, sight: int = 5) -> Unit:
	var unit := Unit.new()
	unit.team = team
	unit.sight_range = sight
	unit.position = at
	add_child(unit)
	return unit


func _count(type_name: String) -> int:
	var found := 0
	for node in manager.find_children("*", "", true, false):
		if node.get_script() != null and node.get_script().resource_path.ends_with(type_name):
			found += 1
	return found


func test_backend_is_active_by_default_and_creates_no_per_unit_nodes() -> void:
	assert_bool(manager.legacy_vision).is_false()
	assert_object(manager.get_vision_grid()).is_not_null()
	var before := manager.get_child_count() + manager.find_children("*", "", true, false).size()
	for i in 50:
		_unit(0, Vector3(5 + i * 0.5, 0, 5), 4)
	manager.step_backend()
	manager.step_backend()
	var after := manager.get_child_count() + manager.find_children("*", "", true, false).size()
	assert_int(after).is_equal(before)
	assert_int(_count("dynamic_circle_2d.gd")).is_equal(0)
	assert_dict(manager.get_vision_data()).is_empty()
	assert_int(manager.find_children("*", "CollisionShape3D", true, false).size()).is_equal(0)


func test_fog_texture_follows_the_viewer() -> void:
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 3)
	manager.step_backend()
	var image := manager.get_visible_image()
	assert_int(image.get_pixel(5, 5).a8).is_equal(255)
	assert_int(image.get_pixel(30, 30).a8).is_equal(0)
	viewer.position = Vector3(30.5, 0, 30.5)
	manager.step_backend()
	assert_int(image.get_pixel(5, 5).a8).is_equal(0)
	assert_int(image.get_pixel(30, 30).a8).is_equal(255)
	# The old place stays explored, in the shroud color.
	var explored := manager.get_explored_image()
	assert_int(explored.get_pixel(5, 5).a8).is_equal(255)
	assert_int(explored.get_pixel(20, 20).a8).is_equal(0)


func test_fog_images_match_the_backend_state() -> void:
	_unit(0, Vector3(10.5, 0, 10.5), 4)
	manager.step_backend()
	var grid := manager.get_vision_grid()
	for y in range(0, 40):
		for x in range(0, 40):
			var cell := Vector2i(x, y)
			assert_bool(manager.get_visible_image().get_pixel(x, y).a8 > 0).is_equal(grid.is_visible(0, cell))
			assert_bool(manager.get_explored_image().get_pixel(x, y).a8 > 0).is_equal(grid.is_explored(0, cell))


func test_hidden_unit_is_revealed_when_a_viewer_approaches() -> void:
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 4)
	var enemy := _unit(1, Vector3(20.5, 0, 5.5), 2)
	manager.step_backend()
	assert_bool(enemy.visible).is_false()
	assert_bool(viewer.visible).is_true()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	viewer.position = Vector3(17.5, 0, 5.5)
	manager.step_backend()
	assert_bool(enemy.visible).is_true()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	assert_array(manager.get_visible_units()).is_empty() # Unit here is not a UnitEntity
	viewer.position = Vector3(5.5, 0, 5.5)
	manager.step_backend()
	assert_bool(enemy.visible).is_false()


func test_a_wall_hides_a_unit_behind_it() -> void:
	_unit(0, Vector3(5.5, 0, 5.5), 8)
	var enemy := _unit(1, Vector3(10.5, 0, 5.5), 2)
	var wall: Array[Vector2i] = [Vector2i(8, 5)]
	manager.set_blocked_cells(wall)
	manager.step_backend()
	assert_bool(enemy.visible).is_false()
	manager.set_blocked_cells(wall, false)
	manager.step_backend()
	assert_bool(enemy.visible).is_true()


func test_e07_events_are_batched_per_team() -> void:
	_unit(0, Vector3(5.5, 0, 5.5), 4)
	_unit(0, Vector3(6.5, 0, 5.5), 4)
	_unit(1, Vector3(7.5, 0, 5.5), 1)
	manager.step_backend()
	var names: Array = log.map(func(e: GameEvent) -> StringName: return e.name)
	assert_int(names.count(GameEvents.VISION_CHANGED)).is_equal(2) # one per team, not per viewer
	assert_int(names.count(GameEvents.ENTITY_REVEALED)).is_equal(2)
	for event in log:
		assert_str(event.validate()).is_empty()


func test_despawned_unit_leaves_the_backend() -> void:
	var enemy := _unit(1, Vector3(6.5, 0, 5.5), 1)
	_unit(0, Vector3(5.5, 0, 5.5), 4)
	manager.step_backend()
	var id := enemy.entity_id
	assert_bool(manager.is_entity_visible(id)).is_true()
	enemy.free()
	manager.step_backend()
	assert_bool(manager.is_entity_visible(id)).is_false()


func test_simulation_units_are_viewers() -> void:
	var sim := SimulationFacade.new()
	add_child(sim)
	manager.simulation = sim
	manager.simulation_team = 0
	manager.simulation_sight_range = 3.0
	var ids := sim.create_units(PackedVector2Array([Vector2(12.5, 12.5)]))
	sim.step_once()
	manager.step_backend()
	assert_bool(manager.get_vision_grid().is_visible(0, Vector2i(12, 12))).is_true()
	assert_bool(manager.get_vision_grid().is_entity_visible(0, ids[0])).is_true()
	manager.simulation = null
	sim.free()


func test_legacy_flag_keeps_the_old_per_unit_path() -> void:
	manager.free()
	manager = load(MANAGER_SCENE).instantiate()
	manager.legacy_vision = true
	manager.fog_size = Vector2i(40, 40)
	add_child(manager)
	assert_object(manager.get_vision_grid()).is_null()
	var unit := _unit(0, Vector3(5, 0, 5), 3)
	unit.add_to_group("revealed_units")
	manager._physics_process(0.016)
	assert_int(manager.get_vision_data().size()).is_equal(1)


func test_node_count_is_flat_at_1000_units_and_the_legacy_path_grows_with_units() -> void:
	var legacy: VisionManager = load(MANAGER_SCENE).instantiate()
	legacy.legacy_vision = true
	legacy.fog_size = Vector2i(40, 40)
	add_child(legacy)
	var base := manager.find_children("*", "", true, false).size()
	var legacy_base := legacy.find_children("*", "", true, false).size()
	for i in 1000:
		var unit := _unit(i % 2, Vector3(1 + (i % 38), 0, 1 + (i / 38) % 38), 3)
		unit.add_to_group("revealed_units")
	manager.step_backend()
	legacy._physics_process(0.016)
	assert_int(manager.find_children("*", "", true, false).size()).is_equal(base)
	# Legacy adds a fog circle, a shroud circle and a shape per unit.
	assert_int(legacy.find_children("*", "", true, false).size() - legacy_base).is_greater_equal(1000)
	assert_int(legacy.get_vision_data().size()).is_greater_equal(1000)
	legacy.free()


func test_walls_survive_a_resize() -> void:
	_unit(0, Vector3(5.5, 0, 5.5), 8)
	var enemy := _unit(1, Vector3(10.5, 0, 5.5), 2)
	var wall: Array[Vector2i] = [Vector2i(8, 5)]
	manager.set_blocked_cells(wall)
	manager.resize(Vector2(40, 40))
	manager.step_backend()
	assert_bool(enemy.visible).is_false()


func test_own_units_stay_shown_and_visible_outside_sight() -> void:
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 2)
	var far_own := _unit(0, Vector3(30.5, 0, 30.5), 1)
	far_own.is_active = false
	manager.step_backend()
	assert_bool(viewer.visible).is_true()
	assert_bool(far_own.visible).is_true()
	assert_bool(manager.is_entity_visible(far_own.entity_id)).is_true()


func test_a_unit_that_becomes_owned_is_shown() -> void:
	_unit(0, Vector3(5.5, 0, 5.5), 2)
	var other := _unit(1, Vector3(30.5, 0, 30.5), 1)
	manager.step_backend()
	assert_bool(other.visible).is_false()
	other.team = 0
	manager.step_backend()
	manager.step_backend()
	assert_bool(other.visible).is_true()


func test_out_of_range_teams_neither_see_nor_are_seen() -> void:
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 4)
	var stray := _unit(5, Vector3(6.5, 0, 5.5), 4)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(stray.entity_id)).is_false()
	# A viewer moved to an invalid team stops seeing (its old backend entry is removed).
	viewer.team = 5
	var enemy := _unit(1, Vector3(7.5, 0, 5.5), 1)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()


func test_changing_observing_team_rebuilds_visibility() -> void:
	var a := _unit(0, Vector3(5.5, 0, 5.5), 4)
	var b := _unit(1, Vector3(30.5, 0, 30.5), 4)
	manager.step_backend()
	assert_bool(a.visible).is_true()
	assert_bool(b.visible).is_false()
	manager.observing_team = 1
	assert_bool(a.visible).is_false()
	assert_bool(b.visible).is_true()


func test_failed_backend_setup_leaves_no_grid() -> void:
	var broken: VisionManager = load(MANAGER_SCENE).instantiate()
	broken.team_count = 0
	broken.fog_size = Vector2i(40, 40)
	add_child(broken)
	assert_bool(broken.legacy_vision).is_true()
	assert_object(broken.get_vision_grid()).is_null()
	broken.step_backend()
	broken.free()


func test_vision_events_require_tick_and_team() -> void:
	for event_name in [GameEvents.VISION_CHANGED, GameEvents.ENTITY_REVEALED, GameEvents.ENTITY_HIDDEN]:
		assert_str(GameEvent.create(event_name).validate()).is_not_empty()
		assert_str(GameEvent.create(event_name, EntityId.INVALID, EntityId.INVALID, null, {"tick": 1, "team": 0}).validate()).is_empty()
