@tool
@icon("res://addons/cohors/icons/movement_system.svg")
class_name MovementSystem
extends Node
## The single movement owner of a world (C-09, M3-02). Units (UnitEntity, UnitEntity2D) register their
## UnitMover here, and once per physics tick the system:
##   1. answers pending orders through DomainNavigation (M11-01): each unit queries the backend of its
##      movement domain (UnitMover.get_domain(), ground by default), one find_paths batch per domain,
##      at most that backend profile's query_budget per tick (the rest wait);
##   2. groups the movers by MovementProfile and movement domain and, per group, advances the path
##      cursors, builds the neighbour lists, and makes one compute_desired_velocities_2d and one
##      integrate_limited_2d call on a MovementBackend bound to that profile (C# stages, M3-01). Units of
##      different domains never separate from each other (an aircraft over a tank);
##   3. keeps every step on walkable ground with one clamp_moves call per group on the backend of the
##      group's domain (C-07): whatever moved a unit (path, separation, a stuck side-step, a passive
##      push), a step into blocked ground slides along it or stops. Physics colliders are not consulted;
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
## Speed limits from attributes (#342): bind_attributes() binds an AttributeBridge (M10-01) and the keys of
## the MovementSpeed attribute (and optionally an acceleration one). Each tick, one resolve_limits batch per
## group then reads every unit's profile max_speed and max_acceleration through its modifiers
## (MovementAttributes in C#): slows, roots and buffs change how fast the unit moves without touching its
## order. Units the set does not know, and every unit without a binding, move with their profile.
## The resolved limits of a group are kept (#357) and read again only when the attribute set's revision
## changes (any modifier or base change, expiry, removal), a unit registers or unregisters, the group's
## units change, the profile is edited, or bind_attributes() is called: an unchanged tick reads no entity
## IDs and makes no resolve_limits call. Reconfiguring the bound AttributeBridge needs bind_attributes()
## again (its attribute IDs are resolved there).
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

## The navigation backend (C-07) of the ground domain. Used when `domain_navigation` is not set: the
## system then routes every query through a ground-only DomainNavigation over this backend, which
## answers exactly what the backend answers on its own.
@export var navigation_backend: Node
## When set, the system prepares `navigation_backend` with this profile at ready, on the world's
## navigation map (2D or 3D by the profile's dimension). Leave it empty for a backend prepared elsewhere.
@export var navigation_profile: NavigationProfile
## Circle obstacles shared by every unit for the avoidance stage: x, y, radius triples on the
## simulation plane (x, z, radius in 3D).
@export var obstacles := PackedFloat32Array()
## Step in _physics_process. Turn it off to drive step() yourself (tests, a fixed-tick world).
@export var auto_step := true

## Domain-aware navigation (M11-01): one backend per MovementDomain, connectors between them. When set,
## it answers every path query and walkability clamp and `navigation_backend` is not read; bind the
## ground backend in it too if ground units move in this world.
var domain_navigation: DomainNavigation

## The ground-only DomainNavigation built over `navigation_backend` when `domain_navigation` is not set,
## and the backend it was built over.
var _ground_navigation: DomainNavigation
var _ground_backend: Node
var _movers: Array[UnitMover] = []
## MovementProfile -> MovementBackend node bound to it.
var _backends: Dictionary = {}
var _warned_profiles: Dictionary = {}
## The bound attribute set and attribute IDs (bind_attributes()); -1 keeps that limit on the profile.
## Typed RefCounted, not AttributeBridge: this script loads with the editor plugin (through the debug dock),
## and a fresh project parses it before the C# global classes exist (clean-install check).
var _attributes: RefCounted
var _max_speed_attribute := -1
var _max_acceleration_attribute := -1
## Resolved speed limits per group: MovementProfile -> domain -> {revision, registrations, movers, limits,
## scales}. See _limits_for().
var _limit_cache: Dictionary = {}
## Bumped by register() and unregister(): an entity ID changes only across them.
var _registrations := 0
var _timings: Dictionary = {}


static func find_for(node: Node) -> MovementSystem:
	if node == null or not node.is_inside_tree():
		return null
	return node.get_tree().get_first_node_in_group(GROUP) as MovementSystem


func _enter_tree() -> void:
	if not Engine.is_editor_hint():
		add_to_group(GROUP)


func _ready() -> void:
	if NodeWarnings.idle_in_editor(self):
		return
	if navigation_backend != null and navigation_profile != null:
		navigation_backend.prepare(navigation_profile, _navigation_map(navigation_profile.dimension))


func _exit_tree() -> void:
	if is_in_group(GROUP):
		remove_from_group(GROUP)
	for profile: MovementProfile in _backends:
		if profile.changed.is_connected(_on_profile_changed):
			profile.changed.disconnect(_on_profile_changed)


func _physics_process(delta: float) -> void:
	if auto_step:
		step(delta)


## The scene tree warnings (#398): the navigation backend units take their paths from, and the profile
## it is prepared with.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if navigation_backend == null:
		if navigation_profile != null:
			warnings.append("navigation_profile is set but navigation_backend is empty: nothing is prepared and units find no path. Assign the world's navigation backend node.")
		else:
			warnings.append("navigation_backend is empty: units find no path unless code sets domain_navigation. Assign the world's navigation backend node (and navigation_profile to prepare it).")
	warnings.append_array(NodeWarnings.resource_problems("navigation_profile", navigation_profile))
	return warnings


## Adds a mover; registering twice is a no-op. Movers are stepped in registration order.
func register(mover: UnitMover) -> void:
	if mover != null and not _movers.has(mover):
		_movers.append(mover)
		_registrations += 1


func unregister(mover: UnitMover) -> void:
	_movers.erase(mover)
	_registrations += 1


func get_mover_count() -> int:
	return _movers.size()


## Binds the attribute set whose modifiers change the units' speed limits: `max_speed_key` (the game's
## MovementSpeed attribute) and `max_acceleration_key` are keys of `attributes`; an empty key keeps that
## limit on the profile. The profile value is the base and the unit's modifiers apply over it, so a x0.5
## multiply halves the speed and a x0 multiply roots the unit. Null unbinds. Returns "" or the error name
## ("NotConfigured", "UnknownAttribute"); on error the previous binding is kept. Keys are resolved here,
## once, not per tick.
func bind_attributes(attributes: RefCounted, max_speed_key: String, max_acceleration_key := "") -> String:
	var speed := -1
	var acceleration := -1
	if attributes != null:
		if not attributes.is_configured():
			return "NotConfigured"
		if not max_speed_key.is_empty():
			speed = attributes.get_attribute_id(max_speed_key)
		if not max_acceleration_key.is_empty():
			acceleration = attributes.get_attribute_id(max_acceleration_key)
		if (not max_speed_key.is_empty() and speed < 0) or (not max_acceleration_key.is_empty() and acceleration < 0):
			return "UnknownAttribute"
	_attributes = attributes
	_max_speed_attribute = speed
	_max_acceleration_attribute = acceleration
	_limit_cache.clear()
	for profile: MovementProfile in _backends:
		var backend: Node = _backends[profile]
		if is_instance_valid(backend):
			backend.bind_attributes(_attributes, _max_speed_attribute, _max_acceleration_attribute)
	return ""


## The bound attribute set, or null.
func get_attributes() -> RefCounted:
	return _attributes


## Microseconds the last step() spent in each of STEP_PHASES, summed over the profile groups.
func get_step_timings() -> Dictionary:
	return _timings.duplicate()


## One movement step for every registered unit. Runs in _physics_process while `auto_step` is on; turn
## `auto_step` off and call it from your own fixed tick instead.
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
	# MovementProfile -> domain -> movers, each in first-registration order.
	var groups: Dictionary = {}
	for mover in _movers:
		if not groups.has(mover.profile):
			groups[mover.profile] = {}
		var domain := mover.get_domain()
		if not groups[mover.profile].has(domain):
			var group: Array[UnitMover] = []
			groups[mover.profile][domain] = group
		groups[mover.profile][domain].append(mover)
	var navigation := get_navigation()
	for profile: MovementProfile in groups:
		var backend := _backend_for(profile)
		for domain: StringName in groups[profile]:
			if backend == null:
				for mover: UnitMover in groups[profile][domain]:
					if mover.is_moving():
						mover.fail(UnitMover.REASON_INVALID_PROFILE)
				continue
			var walkability: Object = navigation.get_backend(domain) if navigation != null else null
			_step_group(backend, profile, domain, groups[profile][domain], walkability, delta)
	# Forget the limits of groups that no longer exist (they hold their movers).
	for profile: MovementProfile in _limit_cache.keys():
		if not groups.has(profile):
			_limit_cache.erase(profile)
			continue
		for domain: StringName in _limit_cache[profile].keys():
			if not groups[profile].has(domain):
				_limit_cache[profile].erase(domain)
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
	var navigation := get_navigation()
	if navigation == null:
		for mover in pending:
			mover.fail(UnitMover.REASON_NO_NAVIGATION)
		return
	# Pending movers per domain, in registration order; domains in sorted id order (deterministic).
	var by_domain: Dictionary = {}
	for mover in pending:
		var domain := mover.get_domain()
		if not by_domain.has(domain):
			var group: Array[UnitMover] = []
			by_domain[domain] = group
		by_domain[domain].append(mover)
	var domains: Array = by_domain.keys()
	domains.sort_custom(MovementDomainRegistry.sort_ids)
	var batch: Array[UnitMover] = []
	var queries := []
	for domain: StringName in domains:
		if navigation.validate_domain(domain) != DomainNavigation.Reason.OK:
			for mover: UnitMover in by_domain[domain]:
				mover.fail(UnitMover.REASON_NO_NAVIGATION)
			continue
		var backend: Object = navigation.get_backend(domain)
		var budget := DEFAULT_QUERY_BUDGET
		var nav_profile: Variant = backend.get("Profile")
		if nav_profile is Resource and nav_profile.get("query_budget") != null:
			budget = maxi(1, nav_profile.query_budget)
		var dimension: int = backend.get_dimension()
		var taken := 0
		for mover: UnitMover in by_domain[domain]:
			var origin: Variant = mover.get_query_origin()
			if mover.get_dimension() != dimension or (mover.navigation_profile != null
					and navigation.validate_query(mover.navigation_profile, origin) != DomainNavigation.Reason.OK):
				mover.fail(UnitMover.REASON_NO_NAVIGATION)
				continue
			if taken >= budget:
				break
			taken += 1
			batch.append(mover)
			queries.append([domain, origin, domain, mover.target])
	if queries.is_empty():
		return
	# Same-domain routes: one backend find_paths call per domain, never a connector.
	var routes: Array = navigation.find_routes(queries)
	for index in batch.size():
		var route: Array = routes[index] if index < routes.size() else []
		batch[index].accept_path(route[0].path if not route.is_empty() else PackedVector2Array())


## The DomainNavigation that answers this system's queries: `domain_navigation` when set, else a
## ground-only one over `navigation_backend`; null when there is neither (or the backend does not
## implement the C-07 contract).
func get_navigation() -> DomainNavigation:
	if domain_navigation != null:
		return domain_navigation
	if navigation_backend == null or not is_instance_valid(navigation_backend):
		_ground_navigation = null
		_ground_backend = null
		return null
	if _ground_backend != navigation_backend:
		_ground_backend = navigation_backend
		_ground_navigation = DomainNavigation.new()
		if _ground_navigation.bind_backend(MovementDomain.GROUND, navigation_backend) != DomainNavigation.Reason.OK:
			_ground_navigation = null
	return _ground_navigation


func _step_group(backend: Node, profile: MovementProfile, domain: StringName, movers: Array[UnitMover], walkability: Object, delta: float) -> void:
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
	# Speed limits from attributes: [max_speed, max_acceleration] per unit, read again only on a change.
	var limits := PackedFloat32Array()
	var scales := PackedFloat64Array()
	if _attributes != null:
		var entry := _limits_for(backend, profile, domain, movers)
		limits = entry.limits
		scales = entry.scales
	var limited := limits.size() == 2 * count
	if not limited:
		limits = PackedFloat32Array()
	var profile_speed := profile.max_speed
	for index in count:
		var mover := movers[index]
		mover.max_speed = limits[2 * index] if limited else profile_speed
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
		if limited:
			# The stages ran at the profile speed and are linear in it: scale to each unit's own speed.
			desired[index] *= scales[index]
		movers[index].neighbor_count = offsets[index + 1] - offsets[index] if has_rows else 0
		desired[index] = movers[index].adjust_desired(desired[index], positions[index])
	started = _lap("gather", started)
	var result: Array = backend.integrate_limited_2d(positions, velocities, desired, facings, limits, delta)
	if result.size() != 3:
		return
	var new_positions: PackedVector2Array = result[0]
	var new_velocities: PackedVector2Array = result[1]
	started = _lap("integrate", started)
	_clamp_to_walkable(walkability, movers, positions, new_positions, new_velocities, delta)
	started = _lap("clamp", started)
	for index in count:
		movers[index].end_tick(new_positions[index], new_velocities[index])
	_lap("apply", started)


## The group's resolved limits: {limits: [max_speed, max_acceleration] per unit (empty when the backend
## gave none), scales: effective / profile max_speed per unit}. Kept per profile and domain and reused
## while the attribute set's revision, the registrations, and the group's movers (same units, same order)
## are unchanged; otherwise the entity IDs are packed and one resolve_limits call reads them again.
func _limits_for(backend: Node, profile: MovementProfile, domain: StringName, movers: Array[UnitMover]) -> Dictionary:
	var revision: int = _attributes.get_revision()
	var by_domain: Dictionary = _limit_cache.get(profile, {})
	var cached: Dictionary = by_domain.get(domain, {})
	if (not cached.is_empty() and cached.revision == revision and cached.registrations == _registrations
			and cached.movers == movers):
		return cached
	var count := movers.size()
	var entities := PackedInt64Array()
	entities.resize(count)
	for index in count:
		entities[index] = movers[index].get_entity_id()
	var limits: PackedFloat32Array = backend.resolve_limits(entities)
	var scales := PackedFloat64Array()
	if limits.size() == 2 * count:
		scales.resize(count)
		var profile_speed := profile.max_speed
		for index in count:
			scales[index] = limits[2 * index] / profile_speed
	else:
		limits = PackedFloat32Array()
	var entry := {"revision": revision, "registrations": _registrations, "movers": movers.duplicate(),
		"limits": limits, "scales": scales}
	by_domain[domain] = entry
	_limit_cache[profile] = by_domain
	return entry


## Adds the time since `since` to a phase and returns now.
func _lap(phase: String, since: int) -> int:
	var now := Time.get_ticks_usec()
	_timings[phase] += now - since
	return now


## Keeps every step on walkable ground: one clamp_moves call (C-07) on `walkability`, the backend of the
## group's domain, for the units of its dimension that moved. A clamped unit takes the clamped position,
## and its velocity becomes the step it really made (it slides along a wall or stops against it), so
## stuck prevention sees it held. Without a backend (an unbound domain), or when the backend returns
## nothing (unprepared), the steps are kept as integrated.
func _clamp_to_walkable(walkability: Object, movers: Array[UnitMover], before: PackedVector2Array,
		after: PackedVector2Array, velocities: PackedVector2Array, delta: float) -> void:
	if walkability == null or not is_instance_valid(walkability) or delta <= 0.0:
		return
	var dimension: int = walkability.get_dimension()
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
	var clamped: Variant = walkability.clamp_moves(froms, tos)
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
	if _attributes != null:
		backend.bind_attributes(_attributes, _max_speed_attribute, _max_acceleration_attribute)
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
	_limit_cache.erase(profile)


func _navigation_map(dimension: int) -> RID:
	var viewport := get_viewport()
	if viewport == null:
		return RID()
	if dimension == SpatialDimension.DIM_2D:
		var world_2d := viewport.find_world_2d()
		return world_2d.navigation_map if world_2d != null else RID()
	var world_3d := viewport.find_world_3d()
	return world_3d.navigation_map if world_3d != null else RID()
