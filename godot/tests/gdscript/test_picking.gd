extends GdUnitTestSuite
## M0-10: the dimension-aware picking seam. Projection is tested with fixed cameras in a SubViewport,
## not the live window; 3D picking is checked against a ground and a unit, and on the 3D sandbox.

const EPSILON_2 := Vector2(0.01, 0.01)
const EPSILON_3 := Vector3(0.01, 0.01, 0.01)
const SANDBOX_3D := "res://demo/sandbox/sandbox_3d.tscn"


func _viewport() -> SubViewport:
	var viewport: SubViewport = auto_free(SubViewport.new())
	viewport.size = Vector2i(800, 600)
	viewport.own_world_3d = true
	add_child(viewport)
	return viewport


func _viewport_3d() -> SubViewport:
	var viewport := _viewport()
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.look_at_from_position(Vector3(0.0, 20.0, 20.0), Vector3.ZERO)
	camera.current = true
	return viewport


func _body_3d(parent: Node, position: Vector3, size: Vector3, layer: int, group: String) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.add_to_group(group)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	parent.add_child(body)
	body.global_position = position
	return body


func test_services_implement_the_seam() -> void:
	var viewport := _viewport_3d()
	assert_array(Picking.missing_methods(PickingService3D.new(viewport.get_camera_3d()))).is_empty()
	assert_array(Picking.missing_methods(PickingService2D.new(viewport))).is_empty()


func test_factory_picks_the_active_dimension() -> void:
	var service_3d := Picking.for_viewport(_viewport_3d())
	assert_object(service_3d).is_instanceof(PickingService3D)
	assert_int(service_3d.get_dimension()).is_equal(SpatialDimension.DIM_3D)
	var viewport_2d := _viewport()
	var camera_2d := Camera2D.new()
	viewport_2d.add_child(camera_2d)
	camera_2d.make_current()
	var service_2d := Picking.for_viewport(viewport_2d)
	assert_object(service_2d).is_instanceof(PickingService2D)
	assert_int(service_2d.get_dimension()).is_equal(SpatialDimension.DIM_2D)
	assert_object(service_2d.get_camera()).is_same(camera_2d)


func test_2d_projection_round_trips_with_a_fixed_transform() -> void:
	var canvas := Transform2D(0.0, Vector2(2.0, 2.0), 0.0, Vector2(400.0, 300.0)).translated_local(Vector2(-150.0, 75.0))
	for world: Vector2 in [Vector2.ZERO, Vector2(150.0, -75.0), Vector2(-321.5, 999.0)]:
		var screen := PickingService2D.world_to_screen_with(canvas, world)
		assert_vector(PickingService2D.screen_to_world_with(canvas, screen)).is_equal_approx(world, EPSILON_2)
	assert_vector(PickingService2D.world_to_screen_with(canvas, Vector2(150.0, -75.0))).is_equal_approx(Vector2(400.0, 300.0), EPSILON_2)


func test_2d_camera_round_trip_and_point_pick() -> void:
	var viewport := _viewport()
	var camera := Camera2D.new()
	camera.position = Vector2(500.0, 200.0)
	camera.zoom = Vector2(2.0, 2.0)
	viewport.add_child(camera)
	camera.make_current()
	var body := StaticBody2D.new()
	body.collision_layer = 2
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 16.0
	shape.shape = circle
	body.add_child(shape)
	viewport.add_child(body)
	body.position = Vector2(520.0, 210.0)
	await get_tree().physics_frame
	await get_tree().process_frame
	var service := PickingService2D.new(viewport)
	# The camera centres (500, 200) at zoom 2 in an 800×600 viewport.
	assert_vector(service.world_to_screen(Vector2(500.0, 200.0))).is_equal_approx(Vector2(400.0, 300.0), EPSILON_2)
	var screen := service.world_to_screen(Vector2(520.0, 210.0))
	assert_vector(service.screen_to_world(screen)).is_equal_approx(Vector2(520.0, 210.0), EPSILON_2)
	assert_object(service.pick(screen, 2).get("collider")).is_same(body)
	assert_dict(service.pick(screen, 1)).is_empty()
	assert_dict(service.pick(Vector2(10.0, 10.0), 2)).is_empty()


func test_3d_projection_round_trips_on_the_ground_plane() -> void:
	var service := PickingService3D.new(_viewport_3d().get_camera_3d())
	for world: Vector3 in [Vector3.ZERO, Vector3(5.0, 0.0, -3.0), Vector3(-7.5, 0.0, 6.25)]:
		var screen := service.world_to_screen(world)
		assert_vector(service.screen_to_world(screen)).is_equal_approx(world, EPSILON_3)
	assert_vector(service.world_to_screen(Vector3.ZERO)).is_equal_approx(Vector2(400.0, 300.0), EPSILON_2)
	# A ray into the sky never meets the ground.
	assert_object(service.screen_to_world(Vector2(400.0, -5000.0))).is_null()


func test_3d_pick_hits_units_and_ground_by_mask() -> void:
	var viewport := _viewport_3d()
	var ground := _body_3d(viewport, Vector3(0.0, -0.5, 0.0), Vector3(100.0, 1.0, 100.0), 1, "surface")
	var unit := _body_3d(viewport, Vector3(4.0, 1.0, 2.0), Vector3(1.0, 2.0, 1.0), 4, "units")
	await get_tree().physics_frame
	await get_tree().physics_frame
	var service := PickingService3D.new(viewport.get_camera_3d())
	var unit_screen := service.world_to_screen(unit.global_position)
	assert_object(service.pick(unit_screen, 4 | 1).get("collider")).is_same(unit)
	assert_object(service.pick(unit_screen, 1).get("collider")).is_same(ground)
	var ground_hit := service.pick(service.world_to_screen(Vector3(-6.0, 0.0, -4.0)), 1)
	assert_object(ground_hit.get("collider")).is_same(ground)
	assert_vector(ground_hit["position"]).is_equal_approx(Vector3(-6.0, 0.0, -4.0), EPSILON_3)


func test_3d_sandbox_picks_through_the_managers_profiles() -> void:
	var scene: Node = auto_free(load(SANDBOX_3D).instantiate())
	add_child(scene)
	for i in 3:
		await get_tree().physics_frame
	var selection: SelectionManager = scene.find_children("*", "SelectionManager", true, false)[0]
	var command: CommandManager = scene.find_children("*", "CommandManager", true, false)[0]
	var service := Picking.for_viewport(scene.get_viewport())
	assert_object(service).is_instanceof(PickingService3D)
	# Box selection over the whole screen projects every own unit through the seam.
	var own_units := get_tree().get_nodes_in_group("units").filter(
		func(unit: Node) -> bool: return unit.team == selection.team)
	assert_array(own_units).is_not_empty()
	var everything := Rect2(Vector2(-1.0e6, -1.0e6), Vector2(2.0e6, 2.0e6))
	assert_int(selection._get_units_in_rect(everything).size()).is_equal(own_units.size())
	# A move command targets the surface: picking the ground at a unit's feet with the command mask.
	var unit: Node3D = own_units[0]
	var feet: Vector2 = service.world_to_screen(unit.global_position + Vector3(1.5, 0.0, 1.5))
	var hit: Dictionary = service.pick(feet, command.picking_profile.command_mask)
	assert_dict(hit).is_not_empty()
	assert_str(command.get_target_group(hit["collider"])).is_not_empty()


func test_profiles_carry_the_masks() -> void:
	var profile := PickingProfile.new()
	assert_int(profile.select_mask).is_equal(3)
	assert_int(profile.command_mask).is_equal(255)
	for path: String in ["res://addons/cohors/features/selection/selection_manager.gd", "res://addons/cohors/features/command/command_manager.gd"]:
		var source := (load(path) as Script).source_code
		assert_bool(source.contains("perform_raycast") or source.contains("Raycaster")).is_false()
