class_name MovementSystem
extends Node
## The single movement owner of a world (C-09, M3-02). Units (UnitEntity, UnitEntity2D) register their
## UnitMover here, and once per physics tick the system:
##   1. answers pending orders with one find_paths batch on the navigation backend (C-07), at most
##      the backend profile's query_budget per tick (the rest wait);
##   2. groups the movers by MovementProfile and, per group, advances the path cursors, builds the
##      neighbour lists, and makes one compute_desired_velocities_2d and one integrate_2d call on a
##      MovementBackend bound to that profile (C# stages, M3-01);
##   3. keeps every step on walkable ground with one clamp_moves call on the navigation backend
##      (C-07): whatever moved a unit (path, separation, a stuck side-step, a passive push), a step into
##      blocked ground slides along it or stops. Physics colliders are not consulted;
##   4. applies the results through each unit's spatial adapter (C-03) and emits the unit signals
##      after the whole batch is applied.
## Every unit works on its simulation plane, so 2D and 3D units share all of this code. Units find the
## system with MovementSystem.find_for(node), through the GROUP group, like the EntityRegistry.
##
## Neighbours come from MovementBackend.neighbor_lists_2d: the spatial hash (C-10; the C++ one, M3-04,
## when steering runs natively, M3-05) refilled every tick, one position batch and one neighbour batch.
## Neighbour order is distance, then batch index (registration order), which keeps the stage sums
## deterministic.
##
## get_step_timings() reports where the last step() spent its time, per phase (STEP_PHASES), for
## benchmarks and the crowd demo (M3-09).

const GROUP := &"cohors_movement_system"
const MOVEMENT_BACKEND := "res://addons/cohors/dotnet/Movement/MovementBackend.cs"
const DEFAULT_QUERY_BUDGET := 64
## The phases of step() that get_step_timings() reports, in order: path queries, the per-unit gather
## (path cursors, packing), neighbour lists, desired velocities, integration, the walkability clamp,
## and the per-unit apply (adapter writes, signals).
const STEP_PHASES: Array[String] = ["paths", "gather", "neighbors", "steering", "integrate", "clamp", "apply"]

## The navigation backend (C-07) that answers path queries.
@export var navigation_backend: Node
## When set, the system prepares `navigation_backend` with this profile at ready, on the world's
## navigation map (2D or 3D by the profile's dimension). Leave it empty for a backend prepared elsewhere.
@export var navigation_profile: NavigationProfile
## Circle obstacles shared by every unit for the avoidance stage: x, y, radius triples on the
## simulation plane (x, z, radius in 3D).
@export var obstacles := PackedFloat32Array()
## Step in _physics_process. Turn it off to drive step() yourself (tests, a fixed-tick world).
@export var auto_step := true

var _movers: Array[UnitMover] = []
## MovementProfile -> MovementBackend node bound to it.
var _backends: Dictionary = {}
var _warned_profiles: Dictionary = {}
var _timings: Dictionary = {}


static func find_for(node: Node) -> MovementSystem:
	if node == null or not node.is_inside_tree():
		return null
	return node.get_tree().get_first_node_in_group(GROUP) as MovementSystem


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	if navigation_backend != null and navigation_profile != null:
		navigation_backend.prepare(navigation_profile, _navigation_map(navigation_profile.dimension))


func _exit_tree() -> void:
	remove_from_group(GROUP)
	for profile: MovementProfile in _backends:
		if profile.changed.is_connected(_on_profile_changed):
			profile.changed.disconnect(_on_profile_changed)


func _physics_process(delta: float) -> void:
	if auto_step:
		step(delta)


## Adds a mover; registering twice is a no-op. Movers are stepped in registration order.
func register(mover: UnitMover) -> void:
	if mover != null and not _movers.has(mover):
		_movers.append(mover)


func unregister(mover: UnitMover) -> void:
	_movers.erase(mover)


func get_mover_count() -> int:
	return _movers.size()


## Microseconds the last step() spent in each of STEP_PHASES, summed over the profile groups.
func get_step_timings() -> Dictionary:
	return _timings.duplicate()


## One movement tick for every registered unit.
func step(delta: float) -> void:
	for phase in STEP_PHASES:
		_timings[phase] = 0
	var started := Time.get_ticks_usec()
	var live: Array[UnitMover] = []
	for mover in _movers:
		if is_instance_valid(mover.spatial.get_host()):
			live.append(mover)
	_movers = live
	_answer_path_queries()
	_timings.paths = Time.get_ticks_usec() - started
	var groups: Dictionary = {}
	for mover in _movers:
		if not groups.has(mover.profile):
			var group: Array[UnitMover] = []
			groups[mover.profile] = group
		groups[mover.profile].append(mover)
	for profile: MovementProfile in groups:
		var backend := _backend_for(profile)
		if backend == null:
			for mover: UnitMover in groups[profile]:
				if mover.is_moving():
					mover.fail(UnitMover.REASON_INVALID_PROFILE)
			continue
		_step_group(backend, profile, groups[profile], delta)
	# Signals last, so a listener that frees a unit or issues an order sees a consistent world.
	started = Time.get_ticks_usec()
	for mover in _movers.duplicate():
		if mover.has_events():
			mover.flush_events()
	_timings.apply += Time.get_ticks_usec() - started


func _answer_path_queries() -> void:
	var pending: Array[UnitMover] = []
	for mover in _movers:
		if mover.state == UnitMover.State.PENDING:
			pending.append(mover)
	if pending.is_empty():
		return
	if navigation_backend == null or not is_instance_valid(navigation_backend):
		for mover in pending:
			mover.fail(UnitMover.REASON_NO_NAVIGATION)
		return
	var budget := DEFAULT_QUERY_BUDGET
	var nav_profile: Resource = navigation_backend.get("Profile")
	if nav_profile != null and nav_profile.get("query_budget") != null:
		budget = maxi(1, nav_profile.query_budget)
	var dimension: int = navigation_backend.get_dimension()
	var batch: Array[UnitMover] = []
	var queries := []
	for mover in pending:
		if mover.get_dimension() != dimension:
			mover.fail(UnitMover.REASON_NO_NAVIGATION)
			continue
		if batch.size() >= budget:
			break
		batch.append(mover)
		queries.append([mover.get_query_origin(), mover.target])
	if queries.is_empty():
		return
	var results: Array = navigation_backend.find_paths(queries)
	for index in batch.size():
		batch[index].accept_path(results[index] if index < results.size() else PackedVector2Array())


func _step_group(backend: Node, profile: MovementProfile, movers: Array[UnitMover], delta: float) -> void:
	var started := Time.get_ticks_usec()
	var count := movers.size()
	var positions := PackedVector2Array()
	var velocities := PackedVector2Array()
	var targets := PackedVector2Array()
	var modes := PackedByteArray()
	var facings := PackedVector2Array()
	positions.resize(count)
	velocities.resize(count)
	targets.resize(count)
	modes.resize(count)
	facings.resize(count)
	for index in count:
		var mover := movers[index]
		var position := mover.begin_tick()
		var steering := mover.steering_target(position)
		positions[index] = position
		velocities[index] = mover.velocity
		targets[index] = steering[0]
		modes[index] = steering[1]
		facings[index] = mover.facing
	started = _lap("gather", started)
	var neighbors: Array = [PackedInt32Array(), PackedInt32Array()]
	if profile.separation_weight > 0.0 and profile.separation_radius > 0.0 and count > 1:
		neighbors = backend.neighbor_lists_2d(positions, profile.separation_radius)
	started = _lap("neighbors", started)
	var desired: PackedVector2Array = backend.compute_desired_velocities_2d(
		positions, velocities, targets, modes, neighbors[0], neighbors[1], obstacles)
	if desired.size() != count:
		return
	started = _lap("steering", started)
	var offsets: PackedInt32Array = neighbors[0]
	var has_rows := offsets.size() == count + 1
	for index in count:
		movers[index].neighbor_count = offsets[index + 1] - offsets[index] if has_rows else 0
		desired[index] = movers[index].adjust_desired(desired[index], positions[index])
	started = _lap("gather", started)
	var result: Array = backend.integrate_2d(positions, velocities, desired, facings, delta)
	if result.size() != 3:
		return
	var new_positions: PackedVector2Array = result[0]
	var new_velocities: PackedVector2Array = result[1]
	started = _lap("integrate", started)
	_clamp_to_walkable(movers, positions, new_positions, new_velocities, delta)
	started = _lap("clamp", started)
	for index in count:
		movers[index].end_tick(new_positions[index], new_velocities[index])
	_lap("apply", started)


## Adds the time since `since` to a phase and returns now.
func _lap(phase: String, since: int) -> int:
	var now := Time.get_ticks_usec()
	_timings[phase] += now - since
	return now


## Keeps every step on walkable ground: one clamp_moves call (C-07) for the units of the backend's
## dimension that moved. A clamped unit takes the clamped position, and its velocity becomes the step
## it really made (it slides along a wall or stops against it), so stuck prevention sees it held.
## Without a backend, or when the backend returns nothing (unprepared), the steps are kept as integrated.
func _clamp_to_walkable(movers: Array[UnitMover], before: PackedVector2Array, after: PackedVector2Array,
		velocities: PackedVector2Array, delta: float) -> void:
	if navigation_backend == null or not is_instance_valid(navigation_backend) or delta <= 0.0:
		return
	var dimension: int = navigation_backend.get_dimension()
	var is_2d := dimension == SpatialDimension.DIM_2D
	var indices := PackedInt32Array()
	var froms: Variant = PackedVector2Array() if is_2d else PackedVector3Array()
	var tos: Variant = PackedVector2Array() if is_2d else PackedVector3Array()
	for index in movers.size():
		if after[index] == before[index] or movers[index].get_dimension() != dimension:
			continue
		indices.append(index)
		if is_2d:
			froms.append(before[index])
			tos.append(after[index])
		else:
			var height: float = movers[index].get_query_origin().y
			froms.append(Vector3(before[index].x, height, before[index].y))
			tos.append(Vector3(after[index].x, height, after[index].y))
	if indices.is_empty():
		return
	var clamped: Variant = navigation_backend.clamp_moves(froms, tos)
	if clamped == null or clamped.size() != indices.size():
		return
	for k in indices.size():
		var index := indices[k]
		var point: Vector2 = clamped[k] if is_2d else Vector2(clamped[k].x, clamped[k].z)
		if point != after[index]:
			after[index] = point
			velocities[index] = (point - before[index]) / delta


func _backend_for(profile: MovementProfile) -> Node:
	var backend: Node = _backends.get(profile)
	if backend != null and is_instance_valid(backend):
		return backend
	if not profile.is_valid():
		if not _warned_profiles.has(profile):
			_warned_profiles[profile] = true
			push_warning("MovementSystem: invalid MovementProfile (%s); its units cannot move" % ", ".join(profile.get_warnings()))
		return null
	backend = load(MOVEMENT_BACKEND).new()
	backend.name = "MovementBackend%d" % _backends.size()
	add_child(backend)
	if not backend.prepare(profile):
		backend.queue_free()
		return null
	_backends[profile] = backend
	if not profile.changed.is_connected(_on_profile_changed):
		profile.changed.connect(_on_profile_changed.bind(profile))
	return backend


## An edited profile is read again on the next tick (MovementBackend reads it at prepare()).
func _on_profile_changed(profile: MovementProfile) -> void:
	var backend: Node = _backends.get(profile)
	if backend != null and is_instance_valid(backend):
		backend.prepare(profile)
	_warned_profiles.erase(profile)


func _navigation_map(dimension: int) -> RID:
	var viewport := get_viewport()
	if viewport == null:
		return RID()
	if dimension == SpatialDimension.DIM_2D:
		var world_2d := viewport.find_world_2d()
		return world_2d.navigation_map if world_2d != null else RID()
	var world_3d := viewport.find_world_3d()
	return world_3d.navigation_map if world_3d != null else RID()
