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
	assert_object(manager.get_vision_grid()).is_not_null()
	var before := manager.get_child_count() + manager.find_children("*", "", true, false).size()
	for i in 50:
		_unit(0, Vector3(5 + i * 0.5, 0, 5), 4)
	manager.step_backend()
	manager.step_backend()
	var after := manager.get_child_count() + manager.find_children("*", "", true, false).size()
	assert_int(after).is_equal(before)
	assert_int(_count("dynamic_circle_2d.gd")).is_equal(0)
	assert_bool(manager.has_method("get_vision_data")).is_false()
	assert_int(manager.find_children("*", "Area3D", true, false).size()).is_equal(0)
	assert_int(manager.find_children("*", "CollisionShape3D", true, false).size()).is_equal(0)


func test_fog_texture_follows_the_viewer() -> void:
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 3)
	manager.step_backend()
	var image := manager.get_fog_image()
	assert_int(image.get_pixel(5, 5).r8).is_equal(255)
	assert_int(image.get_pixel(30, 30).r8).is_equal(0)
	viewer.position = Vector3(30.5, 0, 30.5)
	manager.step_backend()
	assert_int(image.get_pixel(30, 30).r8).is_equal(255)
	# The old place stays explored, dimmed to explored_alpha; never-seen cells stay 0.
	assert_int(image.get_pixel(5, 5).r8).is_equal(manager.explored_alpha)
	assert_int(image.get_pixel(20, 20).r8).is_equal(0)


func test_fog_image_matches_the_backend_state() -> void:
	var viewer := _unit(0, Vector3(10.5, 0, 10.5), 4)
	manager.step_backend()
	viewer.position = Vector3(25.5, 0, 20.5)
	manager.step_backend()
	var grid := manager.get_vision_grid()
	var image := manager.get_fog_image()
	assert_int(image.get_format()).is_equal(Image.FORMAT_L8)
	assert_that(image.get_size()).is_equal(Vector2i(40, 40))
	var counts := {255: 0, 64: 0, 0: 0}
	for y in range(0, 40):
		for x in range(0, 40):
			var cell := Vector2i(x, y)
			var expected := 255 if grid.is_visible(0, cell) else 64 if grid.is_explored(0, cell) else 0
			assert_int(image.get_pixel(x, y).r8).is_equal(expected)
			counts[expected] += 1
	# All three states are present, so every branch above was checked.
	for value in counts:
		assert_int(counts[value]).is_greater(0)


func test_explored_alpha_sets_the_explored_value() -> void:
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 3)
	manager.explored_alpha = 90
	manager.step_backend()
	viewer.position = Vector3(30.5, 0, 30.5)
	manager.step_backend()
	assert_int(manager.get_fog_image().get_pixel(5, 5).r8).is_equal(90)


func test_fog_texture_is_uploaded_once_per_change_and_never_when_idle() -> void:
	var texture := manager.get_fog_image_texture()
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 3)
	manager.step_backend()
	var uploads := manager.get_fog_upload_count()
	for i in 20:
		manager.step_backend() # nothing moves: no vision change, no upload
	assert_int(manager.get_fog_upload_count()).is_equal(uploads)
	for i in 3:
		viewer.position += Vector3(5, 0, 0)
		manager.step_backend()
		assert_int(manager.get_fog_upload_count()).is_equal(uploads + i + 1)
		manager.step_backend()
		manager.step_backend()
		assert_int(manager.get_fog_upload_count()).is_equal(uploads + i + 1)
	# The texture object is never replaced, so the overlay and the minimap bind it once.
	assert_object(manager.get_fog_image_texture()).is_same(texture)
	assert_that(Vector2i(texture.get_size())).is_equal(Vector2i(40, 40))


func test_no_viewport_renders_the_fog() -> void:
	assert_int(manager.find_children("*", "SubViewport", true, false).size()).is_equal(0)
	assert_int(manager.get_child_count()).is_equal(0)


func test_reveal_fog_shows_every_cell_and_hides_nothing_else() -> void:
	_unit(0, Vector3(5.5, 0, 5.5), 3)
	manager.step_backend()
	manager.reveal_fog = true
	assert_int(manager.get_fog_image().get_pixel(30, 30).r8).is_equal(255)
	assert_bool(manager.get_vision_grid().is_visible(0, Vector2i(30, 30))).is_false()
	manager.reveal_fog = false
	assert_int(manager.get_fog_image().get_pixel(30, 30).r8).is_equal(0)
	assert_int(manager.get_fog_image().get_pixel(5, 5).r8).is_equal(255)


func test_fog_overlay_samples_the_manager_texture() -> void:
	var fog: FogOfWarManager = load("res://addons/cohors/features/vision/fog_of_war.tscn").instantiate()
	fog.vision_manager = manager
	add_child(fog)
	var material := fog.material_override as ShaderMaterial
	assert_object(material.get_shader_parameter("world_visibility_texture")).is_same(manager.get_fog_image_texture())
	assert_float(material.get_shader_parameter("world_units_per_texel")).is_equal(manager.grid_cell_size)
	fog.free()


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


func test_node_count_is_flat_at_1000_units() -> void:
	var base := manager.find_children("*", "", true, false).size()
	for i in 1000:
		_unit(i % 2, Vector3(1 + (i % 38), 0, 1 + (i / 38) % 38), 3)
	manager.step_backend()
	assert_int(manager.find_children("*", "", true, false).size()).is_equal(base)


func test_no_legacy_vision_path_remains() -> void:
	assert_bool("legacy_vision" in manager).is_false()
	for path in ["dynamic_circle_2d.gd", "dynamic_circle_2d.tscn", "visibility_shape_3d.tscn", "unit_vision_data.gd"]:
		assert_bool(FileAccess.file_exists("res://addons/cohors/features/vision/" + path)).is_false()
	assert_object(manager.find_child("VisibilityField", true, false)).is_null()
	assert_object(manager.find_child("EditorOnlyCircle", true, false)).is_null()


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
	assert_object(broken.get_vision_grid()).is_null()
	broken.step_backend()
	broken.free()


func test_vision_events_require_tick_and_team() -> void:
	for event_name in [GameEvents.VISION_CHANGED, GameEvents.ENTITY_REVEALED, GameEvents.ENTITY_HIDDEN]:
		assert_str(GameEvent.create(event_name).validate()).is_not_empty()
		assert_str(GameEvent.create(event_name, EntityId.INVALID, EntityId.INVALID, null, {"tick": 1, "team": 0}).validate()).is_empty()


func test_an_inactive_unit_that_becomes_owned_is_shown() -> void:
	_unit(0, Vector3(5.5, 0, 5.5), 2)
	var other := _unit(1, Vector3(30.5, 0, 30.5), 1)
	other.is_active = false
	manager.step_backend()
	assert_bool(other.visible).is_false()
	other.team = 0
	manager.step_backend()
	assert_bool(other.visible).is_true()
	other.team = 1
	manager.step_backend()
	assert_bool(other.visible).is_false()


# --- #446: timed reveals of an area or an entity ---------------------------------------------------------------

func _names() -> Array:
	return log.map(func(e: GameEvent) -> StringName: return e.name)


func test_reveal_area_shows_cells_and_enemies_for_its_ticks_then_leaves_them_explored() -> void:
	manager.auto_step = false
	_unit(0, Vector3(2.5, 0, 2.5), 2)
	var enemy := _unit(1, Vector3(31.5, 0, 30.5), 1)
	manager.step_backend()
	var live := registry.live_count()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	var handle := manager.reveal_area(0, Vector3(30.5, 0, 30.5), 3.0, 2)
	assert_int(handle).is_greater(0)
	assert_int(manager.get_reveal_ticks_left(handle)).is_equal(2)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	assert_bool(manager.get_vision_grid().is_entity_visible(0, enemy.entity_id)).is_true() # what target acquisition reads
	assert_bool(enemy.visible).is_true()
	assert_int(manager.get_fog_image().get_pixel(30, 30).r8).is_equal(255)
	assert_int(manager.get_fog_image().get_pixel(33, 30).r8).is_equal(255) # 3 cells away: in the radius
	assert_int(manager.get_fog_image().get_pixel(34, 30).r8).is_equal(0)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	assert_int(manager.get_reveal_ticks_left(handle)).is_equal(0) # it ran its two steps
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	assert_bool(enemy.visible).is_false()
	assert_int(manager.get_fog_image().get_pixel(30, 30).r8).is_equal(manager.explored_alpha)
	# A reveal is no entity: nothing registered, no viewer, no marker source.
	assert_int(registry.live_count()).is_equal(live)
	assert_int(manager.get_viewers().size()).is_equal(2) # the two units, no viewer for the reveal
	assert_bool(manager.cancel_reveal(handle)).is_false()


func test_reveal_emits_only_the_events_of_what_it_shows() -> void:
	manager.auto_step = false
	var enemy := _unit(1, Vector3(20.5, 0, 20.5), 0)
	manager.step_backend()
	log.clear()
	manager.reveal_area(0, Vector2(20.5, 20.5), 1.0, 1)
	manager.step_backend()
	var revealed := log.filter(func(e: GameEvent) -> bool: return e.name == GameEvents.ENTITY_REVEALED)
	assert_int(revealed.size()).is_equal(1)
	assert_array(revealed[0].payload["entities"]).is_equal([enemy.entity_id])


func test_cancel_and_extend_a_reveal() -> void:
	manager.auto_step = false
	var enemy := _unit(1, Vector3(20.5, 0, 20.5), 0)
	var handle := manager.reveal_area(0, Vector3(20.5, 0, 20.5), 2.0, 1)
	assert_bool(manager.extend_reveal(handle, 2)).is_true()
	assert_int(manager.get_reveal_ticks_left(handle)).is_equal(3)
	for i in 3:
		manager.step_backend()
		assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	handle = manager.reveal_area(0, Vector3(20.5, 0, 20.5), 2.0, 100)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	assert_bool(manager.cancel_reveal(handle)).is_true()
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	assert_bool(manager.extend_reveal(handle, 5)).is_false()
	assert_bool(manager.cancel_reveal(handle)).is_false()


func test_bad_reveals_return_no_handle() -> void:
	var enemy := _unit(1, Vector3(20.5, 0, 20.5), 0)
	assert_int(manager.reveal_area(2, Vector3.ZERO, 2.0, 5)).is_equal(0)
	assert_int(manager.reveal_area(0, Vector3.ZERO, -1.0, 5)).is_equal(0)
	assert_int(manager.reveal_area(0, Vector3.ZERO, 2.0, 0)).is_equal(0)
	assert_int(manager.reveal_area(0, "here", 2.0, 5)).is_equal(0)
	assert_int(manager.reveal_entity(0, EntityId.INVALID, 2.0, 5)).is_equal(0)
	assert_int(manager.reveal_entity(0, enemy.entity_id, 2.0, 5)).is_greater(0)


func test_a_reveal_ignores_walls_unless_it_respects_line_of_sight() -> void:
	manager.auto_step = false
	var enemy := _unit(1, Vector3(10.5, 0, 5.5), 0)
	var wall: Array[Vector2i] = [Vector2i(8, 5)]
	manager.set_blocked_cells(wall)
	var through := manager.reveal_area(0, Vector3(5.5, 0, 5.5), 8.0, 10)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
	manager.cancel_reveal(through)
	manager.reveal_area(0, Vector3(5.5, 0, 5.5), 8.0, 10, true)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_false()
	assert_int(manager.get_fog_image().get_pixel(7, 5).r8).is_equal(255)


func test_reveal_entity_follows_it_and_radius_zero_shows_it_alone() -> void:
	manager.auto_step = false
	var marked := _unit(1, Vector3(20.5, 0, 20.5), 0)
	var beside := _unit(1, Vector3(20.6, 0, 20.6), 0) # same cell as the marked entity
	var handle := manager.reveal_entity(0, marked.entity_id, 0.0, 10)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(marked.entity_id)).is_true()
	assert_bool(marked.visible).is_true()
	assert_bool(manager.is_entity_visible(beside.entity_id)).is_false() # the entity alone, not its cell
	assert_int(manager.get_fog_image().get_pixel(20, 20).r8).is_equal(0)
	marked.position = Vector3(35.5, 0, 35.5)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(marked.entity_id)).is_true()
	manager.cancel_reveal(handle)
	manager.reveal_entity(0, marked.entity_id, 2.0, 10)
	manager.step_backend()
	assert_int(manager.get_fog_image().get_pixel(35, 35).r8).is_equal(255)
	assert_int(manager.get_fog_image().get_pixel(37, 35).r8).is_equal(255)
	marked.position = Vector3(5.5, 0, 35.5)
	manager.step_backend()
	assert_int(manager.get_fog_image().get_pixel(5, 35).r8).is_equal(255)
	assert_int(manager.get_fog_image().get_pixel(35, 35).r8).is_equal(manager.explored_alpha) # it followed


func test_two_reveals_of_one_entity_last_until_both_end() -> void:
	manager.auto_step = false
	var marked := _unit(1, Vector3(20.5, 0, 20.5), 0)
	var short := manager.reveal_entity(0, marked.entity_id, 0.0, 1)
	var long := manager.reveal_entity(0, marked.entity_id, 0.0, 3)
	assert_int(long).is_not_equal(short)
	manager.step_backend()
	assert_bool(manager.is_entity_visible(marked.entity_id)).is_true()
	manager.step_backend() # the short one has ended
	assert_int(manager.get_reveal_ticks_left(short)).is_equal(0)
	assert_bool(manager.is_entity_visible(marked.entity_id)).is_true()
	assert_bool(manager.cancel_reveal(long)).is_true()
	manager.step_backend()
	assert_bool(manager.is_entity_visible(marked.entity_id)).is_false()


func test_an_entity_reveal_ends_when_the_entity_dies() -> void:
	manager.auto_step = false
	var marked := _unit(1, Vector3(20.5, 0, 20.5), 0)
	var handle := manager.reveal_entity(0, marked.entity_id, 3.0, 100)
	manager.step_backend()
	var id := marked.entity_id
	assert_int(manager.get_fog_image().get_pixel(22, 20).r8).is_equal(255)
	marked.free()
	manager.step_backend()
	assert_int(manager.get_reveal_ticks_left(handle)).is_equal(0)
	assert_bool(manager.cancel_reveal(handle)).is_false()
	assert_bool(manager.is_entity_visible(id)).is_false()
	assert_int(manager.get_fog_image().get_pixel(22, 20).r8).is_equal(manager.explored_alpha)
	assert_int(manager.get_vision_grid().get_reveal_count()).is_equal(0)


func test_reveals_survive_a_resize() -> void:
	manager.auto_step = false
	var enemy := _unit(1, Vector3(20.5, 0, 20.5), 0)
	manager.reveal_area(0, Vector3(20.5, 0, 20.5), 2.0, 10)
	manager.resize(Vector2(50, 50))
	manager.step_backend()
	assert_bool(manager.is_entity_visible(enemy.entity_id)).is_true()
