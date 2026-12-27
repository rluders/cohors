extends GdUnitTestSuite
## #341: GDScript applies area damage through AreaDamageBridge (shape, falloff, team filter, layers, cap) and
## fires blast projectiles from ProjectileData through ProjectileSimulationBridge; damage arrives through the
## sink callable, in EntityId order, with the damage type name and once per target.

const BLUE := 0
const RED := 1

## Every sink call as [target, amount, source, damage_type].
var _calls: Array = []
## Every call of the projectile bridge's direct sink.
var _direct_calls: Array = []


func _id(index: int) -> int:
	return EntityId.pack(index, 1)


func _sink(target: int, amount: int, source: int, damage_type: StringName) -> int:
	_calls.append([target, amount, source, damage_type])
	return amount


func _direct_sink(target: int, amount: int, source: int, damage_type: StringName) -> int:
	_direct_calls.append([target, amount, source, damage_type])
	return amount


func before_test() -> void:
	_calls.clear()
	_direct_calls.clear()


# Red 3 at the centre, red 2 at 2 m, blue 4 at 1 m, red 5 (air) at 3 m, red 6 at 6 m (outside 4 m).
func _make() -> AreaDamageBridge:
	var area := AreaDamageBridge.new()
	area.set_damage_sink(_sink)
	area.set_targets(PackedInt64Array([_id(6), _id(2), _id(5), _id(4), _id(3)]),
		PackedVector2Array([Vector2(16, 0), Vector2(12, 0), Vector2(10, 3), Vector2(11, 0), Vector2(10, 0)]),
		PackedInt32Array([RED, RED, RED, BLUE, RED]),
		PackedInt32Array([TargetLayers.GROUND, TargetLayers.GROUND, TargetLayers.AIR, TargetLayers.GROUND,
			TargetLayers.GROUND]),
		PackedFloat32Array())
	return area


func test_enemies_in_the_radius_are_hit_once_in_id_order() -> void:
	var area := _make()
	var hits := area.apply(_id(1), BLUE, Vector2(10, 0), 0.0, 20, &"siege", {"radius": 4.0})
	assert_array(hits.map(func(h: Dictionary) -> int: return h["target"])).contains_exactly([_id(2), _id(3), _id(5)])
	assert_array(_calls).contains_exactly([
		[_id(2), 20, _id(1), &"siege"],
		[_id(3), 20, _id(1), &"siege"],
		[_id(5), 20, _id(1), &"siege"],
	])
	assert_float(hits[0]["distance"]).is_equal_approx(2.0, 0.0001)
	assert_int(hits[0]["applied"]).is_equal(20)


func test_linear_falloff_friendly_fire_layers_and_cap() -> void:
	var area := _make()
	var hits := area.apply(_id(1), BLUE, Vector2(10, 0), 0.0, 40, &"", {"radius": 4.0, "falloff": "linear",
		"teams": "all", "target_layers": TargetLayers.MASK_GROUND, "max_targets": 2})
	# Ground only drops the air unit; the cap keeps the two nearest: red 3 (0 m) and blue 4 (1 m).
	assert_array(hits.map(func(h: Dictionary) -> int: return h["target"])).contains_exactly([_id(3), _id(4)])
	assert_array(hits.map(func(h: Dictionary) -> int: return h["raw"])).contains_exactly([40, 30])
	assert_array(_calls.map(func(c: Array) -> StringName: return c[3])).contains_exactly([&"", &""])


func test_curve_falloff() -> void:
	var area := _make()
	var hits := area.apply(_id(1), BLUE, Vector2(10, 0), 0.0, 100, &"", {"radius": 4.0, "falloff": "curve",
		"curve": PackedFloat32Array([1.0, 0.2])})
	# Red 2 at 2 m (t = 0.5): 0.6; red 3 at 0: 1; red 5 at 3 m (t = 0.75): 0.4.
	assert_array(hits.map(func(h: Dictionary) -> int: return h["raw"])).contains_exactly([60, 100, 40])


func test_invalid_area_hits_nothing() -> void:
	var area := _make()
	assert_array(area.apply(_id(1), BLUE, Vector2(10, 0), 0.0, 20, &"", {})).is_empty()
	assert_array(area.apply(_id(1), BLUE, Vector2(10, 0), 0.0, 20, &"", {"radius": 4.0, "falloff": "cubic"})).is_empty()
	assert_array(area.apply(_id(1), BLUE, Vector2(10, 0), 0.0, 20, &"", {"radius": 4.0, "teams": "allies"})).is_empty()
	assert_array(area.apply(_id(1), BLUE, Vector2(10, 0), 0.0, 20, &"", {"radius": 4.0, "falloff": "curve"})).is_empty()
	assert_array(_calls).is_empty()


func test_blast_projectile_splashes_through_the_area_bridge() -> void:
	var area := _make()
	var projectiles := ProjectileSimulationBridge.new()
	assert_bool(projectiles.set_damage_sink(_direct_sink)).is_true()
	projectiles.set_area_damage(area)
	projectiles.set_targets(PackedInt64Array([_id(3)]), PackedVector3Array([Vector3(10, 0, 0)]), PackedInt32Array())
	var shell := ProjectileData.new()
	shell.motion = ProjectileData.Motion.ARCING
	shell.arc_height = 2.0
	shell.speed = 20.0
	shell.damage = 30
	shell.damage_type = &"siege"
	shell.blast_radius = 4.0
	shell.blast_falloff = ProjectileData.BlastFalloff.LINEAR
	var id := shell.spawn(projectiles, _id(1), _id(3), Vector3.ZERO, BLUE)
	assert_bool(EntityId.is_valid(id)).is_true()
	projectiles.step(0.25)
	assert_array(_calls).is_empty()
	projectiles.step(0.25)
	# Red 2 at 2 m: 15; red 3 at the impact: 30; red 5 at 3 m: 7.5 -> 8. Blue 4 is spared.
	assert_array(_calls).contains_exactly([
		[_id(2), 15, _id(1), &"siege"],
		[_id(3), 30, _id(1), &"siege"],
		[_id(5), 8, _id(1), &"siege"],
	])
	assert_array(_direct_calls).override_failure_message("a blast must not use the direct damage sink").is_empty()
	var events := projectiles.drain_events()
	assert_str(events[0]["outcome"]).is_equal("hit")
	assert_int(events[0]["applied"]).is_equal(53)


# #353: distances are 3D. Red 2 on the ground and red 3 (air) 8 m above the same spot.
func test_blast_height_decides_who_is_hit() -> void:
	var area := AreaDamageBridge.new()
	area.set_damage_sink(_sink)
	area.set_targets(PackedInt64Array([_id(2), _id(3)]), PackedVector2Array([Vector2(10, 0), Vector2(10, 0)]),
		PackedInt32Array([RED, RED]), PackedInt32Array([TargetLayers.GROUND, TargetLayers.AIR]),
		PackedFloat32Array([0.0, 8.0]))
	var ground := area.apply(_id(1), BLUE, Vector2(10, 0), 0.0, 20, &"", {"radius": 4.0})
	assert_int(ground.size()).is_equal(1)
	assert_int(ground[0]["target"]).is_equal(_id(2))
	var air := area.apply(_id(1), BLUE, Vector2(10, 0), 8.0, 20, &"", {"radius": 4.0})
	assert_int(air.size()).is_equal(1)
	assert_int(air[0]["target"]).is_equal(_id(3))


func test_blast_without_area_damage_is_refused() -> void:
	var projectiles := ProjectileSimulationBridge.new()
	var shell := ProjectileData.new()
	shell.blast_radius = 2.0
	assert_int(shell.spawn(projectiles, _id(1), _id(3), Vector3.ZERO, BLUE)).is_equal(EntityId.INVALID)
	assert_int(projectiles.count).is_equal(0)


# #447: an 8 x 8 building (red 2) centred on (0, 0), walls at ±4, and red 3, a unit of radius 0.5 at (20, 0).
# `heights` empty is 2D; 3D passes them.
func _make_with_building(heights: PackedFloat32Array) -> AreaDamageBridge:
	var area := AreaDamageBridge.new()
	area.set_damage_sink(_sink)
	area.set_targets(PackedInt64Array([_id(2), _id(3)]), PackedVector2Array([Vector2.ZERO, Vector2(20, 0)]),
		PackedInt32Array([RED, RED]), PackedInt32Array(), heights)
	area.set_target_extents(PackedFloat32Array([0.0, 0.5]), PackedVector2Array([Vector2(8, 8)]))
	return area


func _blast(area: AreaDamageBridge, center: Vector2, height: float) -> Array[Dictionary]:
	return area.apply(_id(1), BLUE, center, height, 100, &"", {"radius": 2.5, "falloff": "linear"})


func test_blast_measures_to_the_extent_in_2d() -> void:
	var area := _make_with_building(PackedFloat32Array())
	# On the wall, 4 from the centre: hit fully.
	var wall := _blast(area, Vector2(4, 1), 0.0)
	assert_int(wall.size()).is_equal(1)
	assert_int(wall[0]["raw"]).is_equal(100)
	assert_float(wall[0]["distance"]).is_equal(0.0)
	# Inside the footprint: distance 0.
	assert_int(_blast(area, Vector2(-3, 2), 0.0)[0]["raw"]).is_equal(100)
	# 1.5 from the wall: x 0.4.
	var near := _blast(area, Vector2(5.5, 0), 0.0)
	assert_int(near[0]["raw"]).is_equal(40)
	assert_float(near[0]["distance"]).is_equal_approx(1.5, 0.0001)
	# Just out of reach of the wall.
	assert_array(_blast(area, Vector2(6.51, 0), 0.0)).is_empty()
	# The unit's radius: 1.5 from its centre is 1 from its edge, x 0.6.
	assert_int(_blast(area, Vector2(21.5, 0), 0.0)[0]["raw"]).is_equal(60)


func test_blast_measures_to_the_extent_in_3d() -> void:
	var area := _make_with_building(PackedFloat32Array([0.0, 0.0]))
	# Above the wall, 2 up: x 0.2.
	assert_int(_blast(area, Vector2(4, 3), 2.0)[0]["raw"]).is_equal(20)
	# Inside the footprint, 1 up: x 0.6.
	assert_int(_blast(area, Vector2(1, -2), 1.0)[0]["raw"]).is_equal(60)
	# 1.5 out and 2 up is exactly the radius; 2.01 up is out of reach.
	assert_int(area.apply(_id(1), BLUE, Vector2(5.5, 0), 2.0, 100, &"", {"radius": 2.5}).size()).is_equal(1)
	assert_array(area.apply(_id(1), BLUE, Vector2(5.5, 0), 2.01, 100, &"", {"radius": 2.5})).is_empty()


func test_set_targets_resets_the_extents() -> void:
	var area := _make_with_building(PackedFloat32Array())
	area.set_targets(PackedInt64Array([_id(2)]), PackedVector2Array([Vector2.ZERO]), PackedInt32Array([RED]),
		PackedInt32Array(), PackedFloat32Array())
	# A point again: the wall is 4 from its centre, out of a 2.5 blast.
	assert_array(_blast(area, Vector2(4, 1), 0.0)).is_empty()


func test_projectile_blast_beside_a_building_reaches_its_wall() -> void:
	var area := AreaDamageBridge.new()
	area.set_damage_sink(_sink)
	var projectiles := ProjectileSimulationBridge.new()
	projectiles.set_area_damage(area)
	# The building and red 3 beside its wall at (5, 0); the shell is aimed at red 3.
	area.set_targets(PackedInt64Array([_id(2), _id(3)]), PackedVector2Array([Vector2.ZERO, Vector2(5, 0)]),
		PackedInt32Array([RED, RED]), PackedInt32Array(), PackedFloat32Array([0.0, 0.0]))
	area.set_target_extents(PackedFloat32Array(), PackedVector2Array([Vector2(8, 8)]))
	projectiles.set_targets(PackedInt64Array([_id(3)]), PackedVector3Array([Vector3(5, 0, 0)]), PackedInt32Array())
	var shell := ProjectileData.new()
	shell.motion = ProjectileData.Motion.INSTANT
	shell.damage = 100
	shell.blast_radius = 2.5
	shell.blast_falloff = ProjectileData.BlastFalloff.LINEAR
	shell.spawn(projectiles, _id(1), _id(3), Vector3(20, 0, 0), BLUE)
	projectiles.step(0.1)
	# Red 2's wall is 1 away: x 0.6; red 3 at the impact: full.
	assert_array(_calls).contains_exactly([
		[_id(2), 60, _id(1), &""],
		[_id(3), 100, _id(1), &""],
	])


# #492: a lambda reaches C# without its object, so every later hit would fail as 'null::null' and be lost.
func test_a_lambda_damage_sink_is_refused_and_the_bound_one_keeps_every_hit() -> void:
	var area := _make()
	var lambda := func(_t: int, _a: int, _s: int, _d: StringName) -> int: return 0
	assert_error(func() -> void: assert_bool(area.set_damage_sink(lambda)).is_false()).is_push_error(
		"AreaDamageBridge.set_damage_sink: the damage sink must be a bound method on a live object, such as "
		+ "damage_system.apply_damage; a GDScript lambda or a callable without a valid object cannot be called "
		+ "later, so it is refused")
	var hits := area.apply(_id(1), BLUE, Vector2(10, 0), 0.0, 20, &"", {"radius": 4.0})
	assert_array(hits.map(func(h: Dictionary) -> int: return h["applied"])).contains_exactly([20, 20, 20])
	assert_int(_calls.size()).is_equal(3)


func test_a_damage_sink_on_a_freed_object_is_refused() -> void:
	var area := AreaDamageBridge.new()
	var owner := Node.new()
	var sink := Callable(owner, &"get_child_count")
	owner.free()
	assert_error(func() -> void: assert_bool(area.set_damage_sink(sink)).is_false()).is_push_error(
		"AreaDamageBridge.set_damage_sink: the damage sink must be a bound method on a live object, such as "
		+ "damage_system.apply_damage; a GDScript lambda or a callable without a valid object cannot be called "
		+ "later, so it is refused")
	assert_bool(area.set_damage_sink(_sink)).is_true()


func test_a_lambda_projectile_damage_sink_is_refused() -> void:
	var projectiles := ProjectileSimulationBridge.new()
	var lambda := func(_t: int, _a: int, _s: int, _d: StringName) -> int: return 0
	assert_error(func() -> void: assert_bool(projectiles.set_damage_sink(lambda)).is_false()).is_push_error(
		"ProjectileSimulationBridge.set_damage_sink: the damage sink must be a bound method on a live object, "
		+ "such as damage_system.apply_damage; a GDScript lambda or a callable without a valid object cannot be "
		+ "called later, so it is refused")
	assert_bool(projectiles.set_damage_sink(_direct_sink)).is_true()
