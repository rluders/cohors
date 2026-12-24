extends GdUnitTestSuite
## #377: BattlefieldMarks2D / BattlefieldMarks3D leave pooled debris and fading ground marks where entities
## are destroyed. Pool limits and reuse, fog, no allocation per event, presentation only.

const MANAGER_SCENE := "res://addons/cohors/features/vision/vision_manager.tscn"
const Kind := BattlefieldMarksCore.Kind

class Unit extends BaseEntity:
	var debris_profile: DebrisProfile

class Wreck2D extends Node2D:
	var team := 1
	var debris_profile: DebrisProfile

var registry: EntityRegistry
var channel: EventChannel
var marks: BattlefieldMarks3D
var profile: DebrisProfile
# Every node a test adds under the suite, freed before the registry.
var _fixtures: Array[Node] = []


func before_test() -> void:
	registry = EntityRegistry.new()
	add_child(registry)
	channel = EventChannel.new()
	channel.domain = &"combat"
	channel.warn_without_listeners = false
	profile = DebrisProfile.new()
	profile.count = 6
	profile.size = 0.2
	profile.speed = 4.0
	profile.debris_seconds = 2.0
	profile.debris_fade_seconds = 1.0
	profile.mark_size = 2.0
	profile.mark_seconds = 5.0
	profile.mark_fade_seconds = 2.0


func after_test() -> void:
	if is_instance_valid(marks):
		marks.free()
	for node in _fixtures:
		if is_instance_valid(node):
			node.free()
	_fixtures.clear()
	registry.free()


func _marks3d(debris := 24, pieces := 12, max_marks := 64, vision: VisionManager = null) -> BattlefieldMarks3D:
	marks = BattlefieldMarks3D.new()
	marks.combat_channel = channel
	marks.registry = registry
	marks.max_debris = debris
	marks.max_pieces = pieces
	marks.max_marks = max_marks
	marks.vision = vision
	add_child(marks)
	return marks


func _unit(team: int, at: Vector3, with_profile := true, sight := 0) -> Unit:
	var unit := Unit.new()
	unit.team = team
	unit.sight_range = sight
	unit.position = at
	unit.debris_profile = profile if with_profile else null
	var components := Node.new()
	components.name = "Components"
	unit.add_child(components)
	var health := DamageableComponent.new()
	health.max_health = 50
	health.event_channel = channel
	components.add_child(health)
	health.owner = unit
	add_child(unit)
	_fixtures.append(unit)
	return unit


func _destroy(unit: Node) -> void:
	channel.emit(GameEvent.create(GameEvents.ENTITY_DESTROYED, unit.entity_id))


func _descendants(node: Node) -> int:
	return node.find_children("*", "", true, false).size()


func _advance(seconds: float, step := 1.0 / 60.0) -> void:
	for i in ceili(seconds / step):
		marks.core.advance(step)


func test_pools_are_built_once_and_never_grow() -> void:
	_marks3d(4, 6, 3)
	assert_int(marks.find_children("Debris*", "Node3D", false, false).size()).is_equal(4)
	assert_int(marks.find_children("*", "MeshInstance3D", true, false).size()).is_equal(4 * 6)
	assert_int(marks.find_children("*", "Decal", true, false).size()).is_equal(3)
	var nodes_before := _descendants(marks)
	var units: Array[Unit] = []
	for i in 10:
		units.append(_unit(1, Vector3(i * 3.0, 0, 4)))
	for i in 200:
		_destroy(units[i % units.size()])
		marks.core.advance(0.01)
	assert_int(_descendants(marks)).is_equal(nodes_before)
	assert_int(marks.core.active_count(Kind.DEBRIS)).is_equal(4)
	assert_int(marks.core.active_count(Kind.MARK)).is_equal(3)


func test_a_full_pool_reuses_the_oldest_slot() -> void:
	_marks3d(2, 4, 3)
	var firsts := [marks.core.mark(profile, 1, Vector3.ZERO), marks.core.mark(profile, 1, Vector3.ONE)]
	marks.core.mark(profile, 1, Vector3.ONE)
	assert_int(marks.core.mark(profile, 1, Vector3.ONE)).is_equal(firsts[0])
	assert_int(marks.core.mark(profile, 1, Vector3.ONE)).is_equal(firsts[1])
	var burst := marks.core.burst(profile, 1, Vector3.ZERO)
	marks.core.burst(profile, 1, Vector3.ZERO)
	assert_int(marks.core.burst(profile, 1, Vector3.ZERO)).is_equal(burst)
	# A profile asks for more pieces than a burst holds: it gets max_pieces.
	profile.count = 50
	var clamped := marks.core.burst(profile, 1, Vector3.ZERO)
	assert_int(marks.core.flying_count(clamped)).is_equal(4)


func test_no_object_is_allocated_per_event() -> void:
	_marks3d(8, 8, 16)
	var unit := _unit(1, Vector3(2, 1, 2))
	var event := GameEvent.create(GameEvents.ENTITY_DESTROYED, unit.entity_id)
	marks.core.on_event(event)
	marks.core.advance(0.016)
	var objects := Performance.get_monitor(Performance.OBJECT_COUNT)
	var nodes := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var resources := Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	for i in 300:
		marks.core.on_event(event)
		marks.core.advance(0.016)
	assert_float(Performance.get_monitor(Performance.OBJECT_COUNT)).is_equal(objects)
	assert_float(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)).is_equal(nodes)
	assert_float(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)).is_equal(resources)


func test_an_entity_without_a_profile_leaves_nothing() -> void:
	_marks3d()
	_destroy(_unit(1, Vector3.ZERO, false))
	assert_int(marks.core.active_count(Kind.DEBRIS)).is_equal(0)
	assert_int(marks.core.active_count(Kind.MARK)).is_equal(0)
	# A profile without pieces leaves only its mark, one without a mark only its pieces.
	profile.count = 0
	_destroy(_unit(1, Vector3.ZERO))
	assert_int(marks.core.active_count(Kind.DEBRIS)).is_equal(0)
	assert_int(marks.core.active_count(Kind.MARK)).is_equal(1)
	profile.count = 3
	profile.mark_size = 0.0
	_destroy(_unit(1, Vector3.ZERO))
	assert_int(marks.core.active_count(Kind.DEBRIS)).is_equal(1)
	assert_int(marks.core.active_count(Kind.MARK)).is_equal(1)


func test_debris_flies_out_lands_on_the_ground_and_fades() -> void:
	_marks3d(4, 8, 4)
	marks.core.ground_height = func(_at: Vector3) -> float: return 2.0
	var unit := _unit(1, Vector3(10, 3, 10))
	_destroy(unit)
	var index := marks.core.last_played(Kind.DEBRIS)
	assert_int(marks.core.flying_count(index)).is_equal(6)
	_advance(0.1)
	var spread := 0.0
	for p in 6:
		spread = maxf(spread, Vector2(marks.core.piece_position(index, p).x - 10, marks.core.piece_position(index, p).z - 10).length())
	assert_float(spread).override_failure_message("the pieces did not fly out").is_greater(0.2)
	_advance(1.5)
	assert_int(marks.core.flying_count(index)).is_equal(0)
	for p in 6:
		var at := marks.core.piece_position(index, p)
		assert_float(at.y).override_failure_message("piece %d is not on the ground" % p).is_between(2.0, 2.0 + profile.size)
	var pieces := (marks.get_node("Debris%d" % index) as Node3D).get_children()
	assert_float((pieces[0] as MeshInstance3D).transparency).is_equal(0.0)
	var rest_scale := (pieces[0] as MeshInstance3D).transform.basis.get_scale().x
	_advance(0.9)  # 2.5 s: half way through the fade
	assert_float((pieces[0] as MeshInstance3D).transparency).is_between(0.3, 0.7)
	# The pieces also shrink as they fade, which the Mobile renderer shows (it ignores transparency).
	assert_float((pieces[0] as MeshInstance3D).transform.basis.get_scale().x / rest_scale).is_between(0.3, 0.7)
	_advance(0.6)
	assert_bool(marks.core.is_active(Kind.DEBRIS, index)).is_false()
	assert_bool((marks.get_node("Debris%d" % index) as Node3D).visible).is_false()
	# The mark sits on the ground under the entity and outlives the debris.
	var decal := marks.get_node("Mark%d" % marks.core.last_played(Kind.MARK)) as Decal
	assert_vector(decal.position).is_equal(Vector3(10, 2, 10))
	assert_bool(decal.visible).is_true()
	assert_float(decal.modulate.a).is_equal_approx(profile.mark_color.a, 0.001)
	_advance(2.9)  # 6 s: half way through its fade
	assert_float(decal.modulate.a).is_between(profile.mark_color.a * 0.3, profile.mark_color.a * 0.7)
	_advance(2.0)
	assert_bool(decal.visible).is_false()
	assert_int(marks.core.active_count(Kind.MARK)).is_equal(0)


func test_fog_hides_new_effects_and_seen_marks_stay_in_explored_cells() -> void:
	var manager: VisionManager = load(MANAGER_SCENE).instantiate()
	manager.fog_size = Vector2i(40, 40)
	add_child(manager)
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), false, 3)
	var seen := _unit(1, Vector3(6.5, 0, 5.5))
	var fogged := _unit(1, Vector3(30.5, 0, 30.5))
	var own_in_fog := _unit(0, Vector3(30.5, 0, 20.5))
	manager.step_backend()
	_marks3d(8, 4, 8, manager)

	_destroy(seen)
	var seen_mark := marks.core.last_played(Kind.MARK)
	var seen_debris := marks.core.last_played(Kind.DEBRIS)
	assert_bool(marks.core.is_shown(Kind.MARK, seen_mark)).is_true()
	assert_bool(marks.core.is_shown(Kind.DEBRIS, seen_debris)).is_true()
	_destroy(fogged)
	var fogged_mark := marks.core.last_played(Kind.MARK)
	var fogged_debris := marks.core.last_played(Kind.DEBRIS)
	assert_bool(marks.core.is_shown(Kind.MARK, fogged_mark)).is_false()
	assert_bool(marks.core.is_shown(Kind.DEBRIS, fogged_debris)).is_false()
	assert_bool((marks.get_node("Mark%d" % fogged_mark) as Decal).visible).is_false()
	assert_bool((marks.get_node("Debris%d" % fogged_debris) as Node3D).visible).is_false()
	# The local team's own wreck always shows.
	_destroy(own_in_fog)
	assert_bool(marks.core.is_shown(Kind.MARK, marks.core.last_played(Kind.MARK))).is_true()

	# The viewer walks to the fogged wreck: its mark and debris show; the first mark's cell is now only
	# explored, and a mark that was seen stays.
	viewer.position = Vector3(29.5, 0, 30.5)
	manager.step_backend()
	assert_bool(manager.get_vision_grid().is_visible(0, Vector2i(6, 5))).is_false()
	assert_bool(manager.get_vision_grid().is_explored(0, Vector2i(6, 5))).is_true()
	assert_bool(marks.core.is_shown(Kind.MARK, seen_mark)).is_true()
	assert_bool(marks.core.is_shown(Kind.MARK, fogged_mark)).is_true()
	assert_bool(marks.core.is_shown(Kind.DEBRIS, fogged_debris)).is_true()
	# Live debris follows the vision like any combat effect: it hides when its cell is no longer seen.
	assert_bool(marks.core.is_shown(Kind.DEBRIS, seen_debris)).is_false()
	manager.free()


# A mark's history is per observing team: switching the observer re-checks every live effect, and a team
# that explored the cell before the wreck fell, but never saw the wreck, does not see its mark.
func test_switching_the_observing_team_rechecks_marks_with_its_own_history() -> void:
	var manager: VisionManager = load(MANAGER_SCENE).instantiate()
	manager.fog_size = Vector2i(40, 40)
	manager.team_count = 3
	add_child(manager)
	_fixtures.append(manager)
	var blue := _unit(0, Vector3(5.5, 0, 5.5), false, 3)
	var red := _unit(1, Vector3(6.5, 0, 5.5), false, 3)
	var wreck := _unit(2, Vector3(6.5, 0, 6.5))
	manager.step_backend()
	red.position = Vector3(30.5, 0, 30.5)
	manager.step_backend()
	assert_bool(manager.get_vision_grid().is_explored(1, Vector2i(6, 6))).is_true()
	assert_bool(manager.get_vision_grid().is_visible(1, Vector2i(6, 6))).is_false()
	_marks3d(4, 4, 4, manager)
	_destroy(wreck)
	var mark := marks.core.last_played(Kind.MARK)
	var debris := marks.core.last_played(Kind.DEBRIS)
	assert_bool(marks.core.is_shown(Kind.MARK, mark)).is_true()
	manager.observing_team = 1
	marks.core.advance(0.016)
	assert_bool(marks.core.is_shown(Kind.MARK, mark)).override_failure_message("red never saw this wreck").is_false()
	assert_bool(marks.core.is_shown(Kind.DEBRIS, debris)).is_false()
	assert_bool((marks.get_node("Mark%d" % mark) as Decal).visible).is_false()
	manager.observing_team = 0
	marks.core.advance(0.016)
	assert_bool(marks.core.is_shown(Kind.MARK, mark)).is_true()
	assert_object(blue).is_not_null()


# #377 review: a building's debris starts from its footprint and its height, not from one point.
func test_spread_and_start_height_set_the_start_area() -> void:
	_marks3d(2, 12, 2)
	profile.count = 12
	profile.spread = 3.0
	profile.start_height = 2.0
	var index := marks.core.burst(profile, 1, Vector3(10, 0.5, 10))
	var farthest := 0.0
	var highest := 0.0
	for p in 12:
		var at := marks.core.piece_position(index, p)
		var away := Vector2(at.x - 10, at.z - 10).length()
		farthest = maxf(farthest, away)
		highest = maxf(highest, at.y)
		assert_float(away).override_failure_message("piece %d starts outside the spread" % p).is_less_equal(3.0 + profile.size)
		assert_float(at.y).is_between(0.5, 0.5 + 2.0)
	assert_float(farthest).override_failure_message("every piece starts at the centre").is_greater(1.0)
	assert_float(highest).is_greater(1.0)
	# Without a spread, every piece starts within one piece size of the position.
	profile.spread = 0.0
	profile.start_height = 0.0
	index = marks.core.burst(profile, 1, Vector3(10, 0.5, 10))
	for p in 12:
		var at := marks.core.piece_position(index, p)
		assert_float(Vector2(at.x - 10, at.z - 10).length()).is_less_equal(profile.size)
		assert_float(at.y).is_equal_approx(0.5, 0.0001)


func test_marks_are_presentation_only() -> void:
	_marks3d()
	var units: Array[Unit] = []
	for i in 8:
		units.append(_unit(1, Vector3(i, 0, 0)))
	# The piece motion has its own generator: the global one is not consumed.
	seed(377)
	var expected := randi()
	seed(377)
	for unit in units:
		_destroy(unit)
		_advance(0.2)
	assert_int(randi()).is_equal(expected)
	for unit in units:
		assert_bool(is_instance_valid(unit) and unit.is_inside_tree()).is_true()
		assert_int((BaseComponent.find_on(unit, DamageableComponent) as DamageableComponent).current_health).is_equal(50)
		assert_int(unit.get_child_count()).is_equal(1)
	assert_int(marks.find_children("*", "CollisionObject3D", true, false).size()).is_equal(0)


func test_2d_presenter_draws_marks_under_debris_and_unsubscribes_on_exit() -> void:
	var marks2d := BattlefieldMarks2D.new()
	marks2d.combat_channel = channel
	marks2d.registry = registry
	marks2d.max_debris = 3
	marks2d.max_pieces = 4
	marks2d.max_marks = 5
	marks2d.effect_scale = 24.0
	add_child(marks2d)
	assert_int(marks2d.find_children("*", "Sprite2D", true, false).size()).is_equal(3 * 4 + 5)
	assert_str(marks2d.get_child(0).name).is_equal("Marks")
	var unit := Unit.new()
	unit.team = 1
	unit.debris_profile = profile
	add_child(unit)
	marks2d.core.position_of = func(_entity: Node) -> Variant: return Vector3(2, 0.5, 3)
	var nodes_before := _descendants(marks2d)
	for i in 20:
		_destroy(unit)
	assert_int(_descendants(marks2d)).is_equal(nodes_before)
	assert_int(marks2d.core.active_count(Kind.DEBRIS)).is_equal(3)
	assert_int(marks2d.core.active_count(Kind.MARK)).is_equal(5)
	var mark := marks2d.get_node("Marks/Mark%d" % marks2d.core.last_played(Kind.MARK)) as Sprite2D
	assert_vector(mark.position).is_equal(Vector2(48, 72))
	# A flying piece is lifted up the screen by its height; a landed one lies at its ground position.
	var index := marks2d.core.last_played(Kind.DEBRIS)
	var piece := marks2d.get_node("Debris%d" % index).get_child(0) as Sprite2D
	var at := marks2d.core.piece_position(index, 0)
	assert_float(piece.position.y).is_equal_approx((at.z - at.y) * 24.0, 0.01)
	for i in 120:
		marks2d.core.advance(1.0 / 60.0)
	at = marks2d.core.piece_position(index, 0)
	assert_float(piece.position.y).is_equal_approx((at.z - at.y) * 24.0, 0.01)
	assert_float(at.y).is_less(profile.size)
	assert_bool(channel.is_subscribed(marks2d.core.on_event)).is_true()
	var core := marks2d.core
	marks2d.free()
	unit.free()
	assert_bool(channel.is_subscribed(core.on_event)).is_false()


# #377 review: by default a 2D presenter places an entity's global position in its own space, so effects
# sit on the entity under a scaled parent; a null texture in a profile falls back to the default square.
func test_2d_presenter_places_entities_under_a_scaled_parent() -> void:
	var world := Node2D.new()
	world.position = Vector2(100, 50)
	world.scale = Vector2(24, 24)
	add_child(world)
	_fixtures.append(world)
	var marks2d := BattlefieldMarks2D.new()
	marks2d.combat_channel = channel
	marks2d.registry = registry
	marks2d.max_debris = 2
	marks2d.max_pieces = 3
	marks2d.max_marks = 2
	world.add_child(marks2d)
	var wreck := Wreck2D.new()
	wreck.debris_profile = profile
	profile.count = 3
	profile.textures = [null] as Array[Texture2D]
	wreck.position = Vector2(2, 3)
	world.add_child(wreck)
	var id := EntityId.pack(77, 1)
	marks2d.core.resolve = func(asked: int) -> Object: return wreck if asked == id else null
	channel.emit(GameEvent.create(GameEvents.ENTITY_DESTROYED, id))
	var mark := marks2d.get_node("Marks/Mark%d" % marks2d.core.last_played(Kind.MARK)) as Sprite2D
	assert_vector(mark.position).is_equal(Vector2(2, 3))
	var piece := marks2d.get_node("Debris%d" % marks2d.core.last_played(Kind.DEBRIS)).get_child(0) as Sprite2D
	assert_object(piece.texture).is_not_null()
	marks2d.core.advance(0.016)
	assert_float(Vector2(piece.position.x - 2, piece.position.y - 3).length()).is_less(1.0)
