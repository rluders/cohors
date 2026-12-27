extends GdUnitTestSuite
## #397: the editor viewport gizmos' geometry as plain functions (values in, shapes out), without the editor:
## attack rings per stance, the range and rally handles, vision outline and eye height, the building
## footprint and exit cell (the same cell ProductionComponent picks), formation slots, and the blast radius.
## The handle drag and its undo go through a fake undo/redo with EditorUndoRedoManager's calls; the 3D drag
## with a component selected (#477) goes through the module's 3D input path with a real camera.

const Geometry := preload("res://addons/cohors/editor/gizmos/gizmo_geometry.gd")
const GizmosModule := preload("res://addons/cohors/editor/modules/gizmos_editor_module.gd")
const GizmoPlugin3D := preload("res://addons/cohors/editor/gizmos/gizmo_plugin_3d.gd")
const GizmoInput3D := preload("res://addons/cohors/editor/gizmos/gizmo_input_3d.gd")


class Entity3D extends Node3D:
	var team := 0
	var sight_range := 8


class Entity2D extends Node2D:
	var team := 0
	var sight_range := 120
	var vision_facing := Vector2.RIGHT
	var vision_cone_angle := PI / 2.0
	var vision_eye_offset := 3.0


## The calls the gizmos module makes on EditorUndoRedoManager, applied to the objects like the real one.
class FakeUndoRedo extends RefCounted:
	var actions: Array[Dictionary] = []
	var _pending := {}

	func create_action(action_name: String, _merge := 0, _context: Object = null) -> void:
		_pending = {"name": action_name, "do": [], "undo": []}

	func add_do_property(target: Object, property: StringName, value: Variant) -> void:
		_pending["do"].append([target, property, value])

	func add_undo_property(target: Object, property: StringName, value: Variant) -> void:
		_pending["undo"].append([target, property, value])

	func commit_action() -> void:
		for entry: Array in _pending["do"]:
			entry[0].set(entry[1], entry[2])
		actions.append(_pending)

	func undo() -> void:
		for entry: Array in actions.pop_back()["undo"]:
			entry[0].set(entry[1], entry[2])


class FakePlugin extends RefCounted:
	var undo_redo := FakeUndoRedo.new()

	func get_undo_redo() -> FakeUndoRedo:
		return undo_redo


func _with_components(entity: Node, components: Array[Node]) -> Node:
	var container := Node.new()
	container.name = "Components"
	entity.add_child(container)
	for component in components:
		container.add_child(component)
		component.owner = entity
	add_child(entity)
	return auto_free(entity)


func _attack(attack_range: float, stance: UnitStances.Stance) -> AttackComponent:
	var attack := AttackComponent.new()
	attack.auto_step = false
	attack.attack_range = attack_range
	attack.stance = stance
	return attack


func _radii(rings: Array[Dictionary]) -> Array:
	return rings.map(func(ring: Dictionary) -> float: return ring["radius"])


func test_circle_is_closed_at_the_radius_and_empty_without_one() -> void:
	var points := Geometry.circle(5.0, Vector2(1, 2), 32)
	assert_int(points.size()).is_equal(33)
	assert_vector(points[0]).is_equal_approx(points[32], Vector2(0.001, 0.001))
	for point in points:
		assert_float(point.distance_to(Vector2(1, 2))).is_equal_approx(5.0, 0.001)
	assert_bool(Geometry.circle(0.0).is_empty()).is_true()
	assert_bool(Geometry.circle(-1.0).is_empty()).is_true()
	assert_int(Geometry.to_segments(points).size()).is_equal(64)


func test_attack_rings_follow_the_stance_rules() -> void:
	var values := {"attack_range": 10.0, "acquisition_radius": 25.0, "leash": 5.0, "defensive_leash": 3.0}
	values["stance"] = UnitStances.Stance.AGGRESSIVE
	var aggressive := Geometry.attack_rings(values)
	# Weapon range, the scan radius, and leash + weapon range from the anchor.
	assert_array(_radii(aggressive)).contains_exactly([10.0, 25.0, 15.0])
	assert_array(aggressive.map(func(r: Dictionary) -> StringName: return r["name"])).contains_exactly(
			[&"attack_range", &"acquisition_radius", &"leash"])
	values["stance"] = UnitStances.Stance.DEFENSIVE
	assert_array(_radii(Geometry.attack_rings(values))).contains_exactly([10.0, 13.0])
	values["stance"] = UnitStances.Stance.HOLD
	assert_array(_radii(Geometry.attack_rings(values))).contains_exactly([10.0])
	values["stance"] = UnitStances.Stance.PASSIVE
	assert_array(_radii(Geometry.attack_rings(values))).contains_exactly([10.0])
	# An aggressive scan radius of 0 is the weapon range: no second ring; a leash of 0 draws none either.
	var plain := Geometry.attack_rings({"attack_range": 10.0, "stance": UnitStances.Stance.AGGRESSIVE})
	assert_array(_radii(plain)).contains_exactly([10.0])


func test_each_stance_has_its_own_colour() -> void:
	var colours := {}
	for stance in UnitStances.Stance.values():
		var ring: Dictionary = Geometry.attack_rings({"attack_range": 4.0, "stance": stance})[0]
		colours[ring["color"]] = true
	assert_int(colours.size()).is_equal(UnitStances.Stance.size())


func test_range_handle_round_trips_and_snaps() -> void:
	assert_vector(Geometry.range_handle(7.5)).is_equal(Vector2(7.5, 0))
	assert_float(Geometry.range_from_handle(Geometry.range_handle(7.5))).is_equal_approx(7.5, 0.0001)
	# Any direction counts: the range is the distance, snapped to 0.1.
	assert_float(Geometry.range_from_handle(Vector2(0, -12.34))).is_equal_approx(12.3, 0.0001)
	assert_float(Geometry.range_from_handle(Vector2.INF)).is_equal(0.0)


func test_vision_outline_is_a_circle_or_the_backend_cone() -> void:
	var circle := Geometry.vision_outline(6.0, Vector2.ZERO, 0.0)
	for point in circle:
		assert_float(point.length()).is_equal_approx(6.0, 0.001)
	var cone := Geometry.vision_outline(6.0, Vector2.RIGHT, PI / 2.0)
	assert_vector(cone[0]).is_equal(Vector2.ZERO)
	assert_vector(cone[cone.size() - 1]).is_equal(Vector2.ZERO)
	for i in range(1, cone.size() - 1):
		assert_float(cone[i].length()).is_equal_approx(6.0, 0.001)
		assert_float(absf(cone[i].angle())).is_less_equal(PI / 4.0 + 0.001)
	assert_bool(Geometry.vision_outline(0.0, Vector2.RIGHT, 1.0).is_empty()).is_true()


func test_vision_values_take_the_entity_eye_offset_or_the_default() -> void:
	var with_eye: Entity2D = auto_free(Entity2D.new())
	var values := Geometry.vision_values(with_eye, 1.6)
	assert_float(values["radius"]).is_equal(120.0)
	assert_float(values["eye_offset"]).is_equal(3.0)
	assert_vector(values["facing"]).is_equal(Vector2.RIGHT)
	var plain: Entity3D = auto_free(Entity3D.new())
	values = Geometry.vision_values(plain, 2.5)
	assert_float(values["eye_offset"]).is_equal(2.5)
	assert_float(values["cone_angle"]).is_equal(0.0)


func test_footprint_outline_and_cell_grid() -> void:
	var shape := Geometry.footprint(Vector2(4, 2), 1.0)
	var outline: PackedVector2Array = shape["outline"]
	assert_int(outline.size()).is_equal(5)
	assert_vector(outline[0]).is_equal(Vector2(-2, -1))
	assert_vector(outline[2]).is_equal(Vector2(2, 1))
	# 3 inner column lines and 1 inner row line, two points each.
	var grid: PackedVector2Array = shape["grid"]
	assert_int(grid.size()).is_equal((3 + 1) * 2)
	assert_vector(grid[0]).is_equal(Vector2(-1, -1))
	assert_vector(grid[1]).is_equal(Vector2(-1, 1))
	assert_bool(Geometry.footprint(Vector2.ZERO, 1.0)["outline"].is_empty()).is_true()
	assert_bool(Geometry.footprint(Vector2(4, 2), 0.0)["grid"].is_empty()).is_true()


func test_exit_cell_is_the_one_production_picks() -> void:
	for rally: Vector2 in [Vector2.ZERO, Vector2(10, 0), Vector2(-3, -8)]:
		var host: Entity2D = auto_free(Entity2D.new())
		var production := ProductionComponent.new()
		production.footprint_size = Vector2(3, 2)
		production.exit_cell_size = 1.0
		host.add_child(production)
		production.owner = host
		add_child(host)
		production.set_physics_process(false)
		if rally != Vector2.ZERO:
			production.set_rally_point(rally)
		var exit := Geometry.exit_cell(Vector2(3, 2), 1.0, production.exit_search_rings, rally)
		assert_vector(exit["center"]).is_equal(production.find_exit_position())
		assert_int(exit["outline"].size()).is_equal(5)
	assert_bool(Geometry.exit_cell(Vector2(3, 2), 0.0, 3, Vector2.ZERO).is_empty()).is_true()


func test_rally_handle_snaps() -> void:
	assert_vector(Geometry.rally_from_handle(Vector2(3.04, -1.26))).is_equal_approx(Vector2(3.0, -1.3), Vector2(0.0001, 0.0001))
	assert_vector(Geometry.rally_from_handle(Vector2.INF)).is_equal(Vector2.ZERO)


func test_formation_slots_are_the_layout_preview() -> void:
	var layout := FormationLayout.new()
	layout.kind = FormationLayout.Kind.LINE
	layout.spacing = 2.0
	var preview := Geometry.formation(layout, 3)
	var slots: PackedVector2Array = preview["slots"]
	assert_array(Array(slots)).is_equal(Array(layout.get_slots_2d(3)))
	assert_int(preview["circles"].size()).is_equal(3)
	for i in slots.size():
		var ring: PackedVector2Array = preview["circles"][i]
		assert_float(ring[0].distance_to(slots[i])).is_equal_approx(0.8, 0.001)
	assert_bool(Geometry.formation(null, 3).is_empty()).is_true()


func test_blast_sits_at_the_end_of_the_range() -> void:
	var projectile := ProjectileData.new()
	projectile.blast_radius = 2.5
	var shape := Geometry.blast(12.0, projectile)
	assert_vector(shape["center"]).is_equal(Vector2(0, -12))
	assert_float(shape["radius"]).is_equal(2.5)
	projectile.blast_radius = 0.0
	assert_bool(Geometry.blast(12.0, projectile).is_empty()).is_true()
	assert_bool(Geometry.blast(12.0, null).is_empty()).is_true()


func test_entity_shapes_for_a_3d_unit() -> void:
	var attack := _attack(10.0, UnitStances.Stance.AGGRESSIVE)
	attack.acquisition_radius = 20.0
	var entity := _with_components(Entity3D.new(), [attack])
	var shapes := Geometry.entity_shapes(Geometry.Kind.ATTACK, entity)
	assert_int(shapes["lines"].size()).is_equal(2)
	assert_int(shapes["handles"].size()).is_equal(1)
	var handle: Dictionary = shapes["handles"][0]
	assert_vector(handle["position"]).is_equal(Vector2(10, 0))
	assert_object(handle["target"]).is_same(attack)
	var vision := Geometry.entity_shapes(Geometry.Kind.VISION, entity, {"eye_offset": 1.6})
	assert_float(vision["eye"]).is_equal(1.6)
	assert_int(vision["lines"].size()).is_equal(1)
	# No projectile, no production: nothing to draw for those kinds.
	assert_bool(Geometry.entity_shapes(Geometry.Kind.BLAST, entity)["lines"].is_empty()).is_true()
	assert_bool(Geometry.entity_shapes(Geometry.Kind.BUILDING, entity)["lines"].is_empty()).is_true()


func test_entity_shapes_for_a_2d_building() -> void:
	var production := ProductionComponent.new()
	production.footprint_size = Vector2(4, 4)
	production.rally_offset = Vector2(6, 0)
	var entity := _with_components(Entity2D.new(), [production])
	production.set_physics_process(false)
	var shapes := Geometry.entity_shapes(Geometry.Kind.BUILDING, entity)
	# Outline, grid, exit cell, rally line and rally marker.
	assert_int(shapes["lines"].size()).is_equal(5)
	var handle: Dictionary = shapes["handles"][0]
	assert_vector(handle["position"]).is_equal(Vector2(6, 0))
	assert_str(String(handle["property"])).is_equal("rally_offset")


func test_dragging_the_range_handle_sets_attack_range_and_undo_restores_it() -> void:
	var attack := _attack(10.0, UnitStances.Stance.HOLD)
	var entity := _with_components(Entity3D.new(), [attack])
	var module := GizmosModule.new()
	var plugin := FakePlugin.new()
	module._plugin = plugin
	var handle: Dictionary = Geometry.entity_shapes(Geometry.Kind.ATTACK, entity)["handles"][0]
	var restore: Variant = attack.get(handle["property"])
	# The 3D drag: the camera ray hits the ground plane 14 units from the unit.
	var offset := Geometry.ray_to_plane_offset(entity.global_position, Vector3(14, 10, 0), Vector3.DOWN)
	attack.set(handle["property"], Geometry.handle_value(handle, offset))
	module.commit(attack, handle["property"], attack.get(handle["property"]), restore, "Set Attack Range")
	assert_float(attack.attack_range).is_equal_approx(14.0, 0.0001)
	plugin.undo_redo.undo()
	assert_float(attack.attack_range).is_equal(10.0)


# #475 review: a click on a handle, or a drag back to the start, records no undo action.
func test_a_commit_that_changes_nothing_records_no_undo_action() -> void:
	var attack := _attack(10.0, UnitStances.Stance.HOLD)
	_with_components(Entity3D.new(), [attack])
	var module := GizmosModule.new()
	var plugin := FakePlugin.new()
	module._plugin = plugin
	module.commit(attack, &"attack_range", 10.0, 10.0, "Set Attack Range")
	assert_int(plugin.undo_redo.actions.size()).is_equal(0)
	module.commit(attack, &"attack_range", 12.0, 10.0, "Set Attack Range")
	assert_int(plugin.undo_redo.actions.size()).is_equal(1)


# #475 review: the plugin going away during a 2D drag puts the value back and records nothing.
func test_exiting_during_a_2d_drag_restores_the_value() -> void:
	var attack := _attack(10.0, UnitStances.Stance.HOLD)
	_with_components(Entity3D.new(), [attack])
	var module := GizmosModule.new()
	var plugin := FakePlugin.new()
	module._plugin = plugin
	var overlay: RefCounted = load("res://addons/cohors/editor/gizmos/gizmo_overlay_2d.gd").new(module)
	overlay._drag = {"entity": null, "handle": {"target": attack, "property": &"attack_range", "name": "Attack Range"}, "restore": 10.0}
	attack.attack_range = 17.0
	overlay.exit(RefCounted.new())
	assert_float(attack.attack_range).is_equal(10.0)
	assert_int(plugin.undo_redo.actions.size()).is_equal(0)


# #475 review: the gizmos call VisionOverlayModel in the editor, so it must be a tool script.
func test_the_vision_model_the_gizmos_call_runs_in_the_editor() -> void:
	assert_bool((load("res://addons/cohors/debug/vision_overlay_model.gd") as GDScript).is_tool()).is_true()


func test_entity_of_finds_the_entity_from_a_component() -> void:
	var attack := _attack(5.0, UnitStances.Stance.HOLD)
	var entity := _with_components(Entity3D.new(), [attack])
	assert_object(GizmosModule.entity_of(entity)).is_same(entity)
	assert_object(GizmosModule.entity_of(attack)).is_same(entity)
	assert_object(GizmosModule.entity_of(entity.get_node("Components"))).is_null()
	assert_object(GizmosModule.entity_of(null)).is_null()


func test_3d_points_keep_world_distances_on_a_scaled_turned_entity() -> void:
	var node: Node3D = auto_free(Node3D.new())
	node.basis = Basis(Vector3.UP, PI / 2.0).scaled(Vector3(2, 2, 2))
	add_child(node)
	var local := GizmoPlugin3D.lift(PackedVector2Array([Vector2(4, 0)]), node.global_basis.inverse(), 0.0)
	assert_vector(node.global_transform * local[0] - node.global_position).is_equal_approx(Vector3(4, 0, 0), Vector3(0.001, 0.001, 0.001))
	# Turned 90 degrees about +Y, -Z (forward) points to -X: local forward (0, -1) turns to (-1, 0).
	var turned := Vector2(0, -1).rotated(GizmoPlugin3D.facing_angle(node))
	assert_vector(turned).is_equal_approx(Vector2(-1, 0), Vector2(0.001, 0.001))


# #477: a module that is entered with the fake plugin and has its 3D input path, `entities` active as if
# one of their components were selected.
func _module_with_input(plugin: FakePlugin, entities: Array[Node]) -> Object:
	var module := GizmosModule.new()
	module._plugin = plugin
	module._input_3d = GizmoInput3D.new(module)
	module._active = entities
	return module


# A camera above the origin looking down at the ground plane, in the test's viewport.
func _top_camera() -> Camera3D:
	var camera: Camera3D = auto_free(Camera3D.new())
	add_child(camera)
	camera.look_at_from_position(Vector3(0, 20, 2), Vector3.ZERO)
	return camera


# The screen point of world plane offset `point` on the handle plane of `entity`.
func _screen(camera: Camera3D, entity: Node3D, point: Vector2) -> Vector2:
	return camera.unproject_position(entity.global_position + Vector3(point.x, GizmoPlugin3D.LIFT, point.y))


func _press(at: Vector2, button := MOUSE_BUTTON_LEFT, pressed := true) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = pressed
	event.position = at
	return event


func _motion(at: Vector2) -> InputEventMouseMotion:
	var event := InputEventMouseMotion.new()
	event.position = at
	return event


func test_the_3d_input_path_is_for_a_selected_component_only() -> void:
	var attack := _attack(5.0, UnitStances.Stance.HOLD)
	var entity := _with_components(Entity3D.new(), [attack])
	var module := GizmosModule.new()
	assert_bool(module.handles(attack)).is_true()
	# A selected 3D entity keeps the gizmo's own handles.
	assert_bool(module.handles(entity)).is_false()
	assert_bool(module.handles(entity.get_node("Components"))).is_false()
	var attack_2d := _attack(5.0, UnitStances.Stance.HOLD)
	var entity_2d := _with_components(Entity2D.new(), [attack_2d])
	assert_bool(module.handles(entity_2d)).is_true()
	assert_bool(module.handles(attack_2d)).is_true()


func test_a_component_selected_3d_drag_sets_attack_range_and_undo_restores_it() -> void:
	var attack := _attack(10.0, UnitStances.Stance.HOLD)
	var entity: Node3D = _with_components(Entity3D.new(), [attack])
	entity.position = Vector3(1, 2, -1)
	var plugin := FakePlugin.new()
	var module := _module_with_input(plugin, [entity])
	var camera := _top_camera()
	assert_bool(module.forward_3d_gui_input(camera, _press(_screen(camera, entity, Vector2(10, 0))))).is_true()
	assert_bool(module.forward_3d_gui_input(camera, _motion(_screen(camera, entity, Vector2(12, 0))))).is_true()
	assert_bool(module.forward_3d_gui_input(camera, _motion(_screen(camera, entity, Vector2(0, 14))))).is_true()
	assert_float(attack.attack_range).is_equal_approx(14.0, 0.0001)
	assert_bool(module.forward_3d_gui_input(camera, _press(_screen(camera, entity, Vector2(0, 14)), MOUSE_BUTTON_LEFT, false))).is_true()
	# The whole drag is one undoable action.
	assert_int(plugin.undo_redo.actions.size()).is_equal(1)
	assert_str(plugin.undo_redo.actions[0]["name"]).is_equal("Set Attack Range")
	assert_float(attack.attack_range).is_equal_approx(14.0, 0.0001)
	plugin.undo_redo.undo()
	assert_float(attack.attack_range).is_equal(10.0)


func test_a_component_selected_3d_drag_sets_the_rally_offset() -> void:
	var production := ProductionComponent.new()
	production.footprint_size = Vector2(4, 4)
	production.rally_offset = Vector2(6, 0)
	var entity: Node3D = _with_components(Entity3D.new(), [production])
	production.set_physics_process(false)
	var plugin := FakePlugin.new()
	var module := _module_with_input(plugin, [entity])
	var camera := _top_camera()
	assert_bool(module.forward_3d_gui_input(camera, _press(_screen(camera, entity, Vector2(6, 0))))).is_true()
	module.forward_3d_gui_input(camera, _motion(_screen(camera, entity, Vector2(-3, 5))))
	module.forward_3d_gui_input(camera, _press(Vector2.ZERO, MOUSE_BUTTON_LEFT, false))
	assert_vector(production.rally_offset).is_equal_approx(Vector2(-3, 5), Vector2(0.11, 0.11))
	assert_int(plugin.undo_redo.actions.size()).is_equal(1)
	plugin.undo_redo.undo()
	assert_vector(production.rally_offset).is_equal(Vector2(6, 0))


func test_cancelling_a_component_selected_3d_drag_restores_the_value() -> void:
	var attack := _attack(10.0, UnitStances.Stance.HOLD)
	var entity: Node3D = _with_components(Entity3D.new(), [attack])
	var plugin := FakePlugin.new()
	var module := _module_with_input(plugin, [entity])
	var camera := _top_camera()
	for cancel: InputEvent in [_press(Vector2.ZERO, MOUSE_BUTTON_RIGHT), _escape()]:
		module.forward_3d_gui_input(camera, _press(_screen(camera, entity, Vector2(10, 0))))
		module.forward_3d_gui_input(camera, _motion(_screen(camera, entity, Vector2(16, 0))))
		assert_float(attack.attack_range).is_equal_approx(16.0, 0.0001)
		assert_bool(module.forward_3d_gui_input(camera, cancel)).is_true()
		assert_float(attack.attack_range).is_equal(10.0)
		# The release after a cancel is not consumed and records nothing.
		assert_bool(module.forward_3d_gui_input(camera, _press(Vector2.ZERO, MOUSE_BUTTON_LEFT, false))).is_false()
	assert_int(plugin.undo_redo.actions.size()).is_equal(0)
	# Exiting during a drag restores the value too.
	module.forward_3d_gui_input(camera, _press(_screen(camera, entity, Vector2(10, 0))))
	module.forward_3d_gui_input(camera, _motion(_screen(camera, entity, Vector2(18, 0))))
	module._input_3d.exit()
	assert_float(attack.attack_range).is_equal(10.0)
	assert_int(plugin.undo_redo.actions.size()).is_equal(0)


func test_a_click_away_from_the_handles_is_left_to_the_editor() -> void:
	var attack := _attack(10.0, UnitStances.Stance.HOLD)
	var entity: Node3D = _with_components(Entity3D.new(), [attack])
	var module := _module_with_input(FakePlugin.new(), [entity])
	var camera := _top_camera()
	assert_bool(module.forward_3d_gui_input(camera, _press(_screen(camera, entity, Vector2(5, 0))))).is_false()
	assert_bool(module.forward_3d_gui_input(camera, _motion(_screen(camera, entity, Vector2(6, 0))))).is_false()
	assert_float(attack.attack_range).is_equal(10.0)
	# An entity that is not active has no handles to grab.
	module._active.clear()
	assert_bool(module.forward_3d_gui_input(camera, _press(_screen(camera, entity, Vector2(10, 0))))).is_false()


func test_handle_markers_sit_on_the_handles() -> void:
	var segments := GizmoPlugin3D.marker_segments(PackedVector2Array([Vector2(3, 4)]))
	assert_int(segments.size()).is_equal(16 * 2 + 4)
	for point in segments:
		assert_float(point.distance_to(Vector2(3, 4))).is_less_equal(GizmoPlugin3D.MARKER_RADIUS + 0.001)


func _escape() -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE
	event.pressed = true
	return event
