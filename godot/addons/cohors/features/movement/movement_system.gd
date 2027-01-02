@tool
@icon("res://addons/cohors/icons/movement_system.svg")
class_name MovementSystem
extends Node
## The single movement owner of a world (C-09, M3-02). Units (UnitEntity, UnitEntity2D) register their
## UnitMover here, and once per physics tick the system:
##   1. answers pending orders through DomainNavigation (M11-01): each unit queries the backend of its
##      movement domain (UnitMover.get_domain(), ground by default), one find_paths batch per domain,
##      at most that backend profile's query_budget per tick (the rest wait);
##   2. steps the movers in groups of one MovementProfile and one movement domain, with one
##      MoverBatchWorkspace.step_group call (C#, #568) per group: path cursors, neighbour lists, desired
##      velocities, integration, host transforms, timers, and orders. Units of different domains never
##      separate from each other (an aircraft over a tank);
##   3. keeps every step on walkable ground with one clamp batch per group on the backend of the group's
##      domain (C-07, the clamp_moves rule): whatever moved a unit (path, separation, a stuck side-step,
##      a passive push), a step into blocked ground slides along it or stops. Physics colliders are not
##      consulted;
##   4. emits the movers' signals, in registration order, after every group is applied.
## The per-unit state stays in the workspace between ticks. GDScript sends it changes and receives events,
## so a tick in which no order starts or ends runs no GDScript per unit (ADR-009). The groups are kept too,
## and rebuilt when a mover registers, unregisters, or changes profile or domain.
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
## changes (any modifier or base change, expiry, removal), a unit registers or unregisters, the groups
## change, the profile is edited, or bind_attributes() is called: an unchanged tick reads no entity
## IDs and makes no resolve_limits call. Reconfiguring the bound AttributeBridge needs bind_attributes()
## again (its attribute IDs are resolved there).
##
## get_step_timings() reports where the last step() spent its time, per phase (STEP_PHASES), for
## benchmarks and the crowd demo (M3-09).

const GROUP := &"cohors_movement_system"
const MOVEMENT_BACKEND := "res://addons/cohors/dotnet/Movement/MovementBackend.cs"
const WORKSPACE_SCRIPT := "res://addons/cohors/dotnet/Movement/MoverBatchWorkspace.cs"
const DEFAULT_QUERY_BUDGET := 64
## The phases of step() that get_step_timings() reports, in order: path queries, the per-unit gather
## (path cursors, packing), neighbour lists, desired velocities, integration, the walkability clamp,
## and the per-unit apply (adapter writes, signals).
const STEP_PHASES: Array[String] = ["paths", "gather", "neighbors", "steering", "integrate", "clamp", "apply"]
const _WORKSPACE_PHASES: Array[String] = ["gather", "neighbors", "steering", "integrate", "clamp", "apply"]
## MoverBatchWorkspace event codes.
const _EVENT_FINISHED := 0
const _EVENT_PASSIVE_STARTED := 1
const _EVENT_PASSIVE_FINISHED := 2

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
var _timings: Dictionary = {}

## The C# per-unit state (typed RefCounted for the same clean-install reason as _attributes).
var _workspace: RefCounted
## Workspace slot -> UnitMover (null for a free slot).
var _slot_movers: Array[UnitMover] = []
var _next_sequence := 0
## The groups of a step, in first-registration order; the index is the workspace's group number. Each is
## {profile, domain, movers, limits_revision}; a limits_revision of -1 reads the limits again.
var _groups: Array[Dictionary] = []
var _groups_dirty := true
## NavigationProfile -> the domain the groups were built with: the resource can be edited in place.
var _group_domains: Dictionary = {}
## Movers with signals to emit at the end of the step. While flushing, _flushing holds the pass, by
## registration number, _flush_index the next one in it, _flush_position the number being flushed (-1:
## not flushing), and _flush_limit the first number registered after the pass began.
var _flush_queue: Array[UnitMover] = []
var _flushing: Array[UnitMover] = []
var _flush_index := 0
var _flush_position := -1
var _flush_limit := -1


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
	if mover == null or mover._system == self:
		return
	if is_instance_valid(mover._system):
		mover._system.unregister(mover)
	elif mover._workspace != null:
		mover._detach()  # its system was freed
	var workspace := _get_workspace()
	var slot: int = workspace.acquire_slot(mover.spatial.get_host())
	if slot < 0:
		return
	if slot >= _slot_movers.size():
		_slot_movers.resize(slot + 1)
	_slot_movers[slot] = mover
	_movers.append(mover)
	mover._attach(self, workspace, slot, _next_sequence)
	_next_sequence += 1
	_groups_dirty = true
	if mover.has_events():
		_queue_flush(mover)


func unregister(mover: UnitMover) -> void:
	if mover == null or mover._system != self:
		return
	_movers.erase(mover)
	_release(mover)


func _release(mover: UnitMover) -> void:
	var slot := mover._slot
	mover._detach()
	_slot_movers[slot] = null
	_workspace.release_slot(slot)
	_groups_dirty = true


func get_mover_count() -> int:
	return _movers.size()


func _get_workspace() -> RefCounted:
	if _workspace == null:
		_workspace = load(WORKSPACE_SCRIPT).new()
	return _workspace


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
	_forget_limits()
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


## Managed allocations (bytes) and GC collections (Gen0/1/2) of the C# workspace since the previous
## call, as [bytes, gen0, gen1, gen2]. Diagnostic only: the GDScript glue has its own allocations.
func get_step_allocations() -> PackedInt64Array:
	if _workspace == null:
		return PackedInt64Array()
	return _workspace.get_allocation_delta()


## One movement step for every registered unit. Runs in _physics_process while `auto_step` is on; turn
## `auto_step` off and call it from your own fixed tick instead.
func step(delta: float) -> void:
	for phase in STEP_PHASES:
		_timings[phase] = 0
	var started := Time.get_ticks_usec()
	_get_workspace()
	if _workspace.has_freed_hosts():
		_drop_freed_hosts()
	if _groups_dirty or _domains_changed():
		_build_groups()
	_timings.gather = Time.get_ticks_usec() - started
	started = Time.get_ticks_usec()
	_answer_path_queries()
	_timings.paths = Time.get_ticks_usec() - started
	var navigation := get_navigation()
	for index in _groups.size():
		var group := _groups[index]
		var backend := _backend_for(group.profile)
		if backend == null:
			for mover: UnitMover in group.movers:
				if mover.is_moving():
					mover.fail(UnitMover.REASON_INVALID_PROFILE)
			continue
		_step_group(index, group, backend, navigation.get_backend(group.domain) if navigation != null else null, delta)
	# Signals last, so a listener that frees a unit or issues an order sees a consistent world.
	started = Time.get_ticks_usec()
	_flush_events()
	_timings.apply += Time.get_ticks_usec() - started


func _drop_freed_hosts() -> void:
	var live: Array[UnitMover] = []
	for mover in _movers:
		if is_instance_valid(mover.spatial.get_host()):
			live.append(mover)
		else:
			_release(mover)
	_movers = live


func _domains_changed() -> bool:
	for nav_profile: NavigationProfile in _group_domains:
		if nav_profile.domain != _group_domains[nav_profile]:
			return true
	return false


func _build_groups() -> void:
	_groups_dirty = false
	_group_domains.clear()
	# MovementProfile -> domain -> movers, each in first-registration order.
	var by_profile: Dictionary = {}
	for mover in _movers:
		if mover.navigation_profile != null:
			_group_domains[mover.navigation_profile] = mover.navigation_profile.domain
		if not by_profile.has(mover.profile):
			by_profile[mover.profile] = {}
		var domain := mover.get_domain()
		if not by_profile[mover.profile].has(domain):
			var movers: Array[UnitMover] = []
			by_profile[mover.profile][domain] = movers
		by_profile[mover.profile][domain].append(mover)
	_groups.clear()
	_workspace.clear_groups()
	for profile: MovementProfile in by_profile:
		for domain: StringName in by_profile[profile]:
			var movers: Array[UnitMover] = by_profile[profile][domain]
			var slots := PackedInt32Array()
			for mover in movers:
				slots.append(mover._slot)
			_workspace.add_group(slots)
			_groups.append({"profile": profile, "domain": domain, "movers": movers, "limits_revision": -1})


## Queues a mover whose first event was just raised. Events raised by a listener during the flush are
## emitted in the same pass when their mover's turn is still to come, and in the next step otherwise.
func _queue_flush(mover: UnitMover) -> void:
	if _flush_position < 0 or mover._sequence <= _flush_position or mover._sequence >= _flush_limit:
		_flush_queue.append(mover)
	elif not _flushing.has(mover):
		# Never before the next one: a mover that left during the pass may have broken the order.
		_flushing.insert(maxi(_flush_index, _flushing.bsearch_custom(mover, _registered_before)), mover)


func _flush_events() -> void:
	if _flush_queue.is_empty():
		return
	for mover in _flush_queue:
		if mover._system == self:
			_flushing.append(mover)
	_flush_queue.clear()
	_flushing.sort_custom(_registered_before)
	_flush_limit = _next_sequence
	_flush_index = 0
	while _flush_index < _flushing.size():
		var mover := _flushing[_flush_index]
		_flush_index += 1
		_flush_position = mover._sequence
		if mover.has_events():
			mover.flush_events()
	_flushing.clear()
	_flush_position = -1


static func _registered_before(a: UnitMover, b: UnitMover) -> bool:
	return a._sequence < b._sequence


func _answer_path_queries() -> void:
	var slots: PackedInt32Array = _workspace.get_pending_slots()
	if slots.is_empty():
		return
	var navigation := get_navigation()
	if navigation == null:
		for slot in slots:
			_slot_movers[slot].fail(UnitMover.REASON_NO_NAVIGATION)
		return
	# Domain -> {valid, dimension, budget, movers, queries}, filled in registration order. The scan stops
	# when every domain has its budget: a large group order waits in the queue for many ticks.
	var by_domain: Dictionary = {}
	for group in _groups:
		by_domain[group.domain] = null
	var open := by_domain.size()
	for slot in slots:
		var mover := _slot_movers[slot]
		var domain := mover.get_domain()
		if by_domain[domain] == null:
			by_domain[domain] = _open_queries(navigation, domain)
		var entry: Dictionary = by_domain[domain]
		if not entry.valid:
			mover.fail(UnitMover.REASON_NO_NAVIGATION)
			continue
		if entry.movers.size() >= entry.budget:
			continue
		var origin: Variant = mover.get_query_origin()
		if mover.get_dimension() != entry.dimension or (mover.navigation_profile != null
				and navigation.validate_query(mover.navigation_profile, origin) != DomainNavigation.Reason.OK):
			mover.fail(UnitMover.REASON_NO_NAVIGATION)
			continue
		entry.movers.append(mover)
		entry.queries.append([domain, origin, domain, mover.target])
		if entry.movers.size() >= entry.budget:
			open -= 1
			if open == 0:
				break
	# One batch, its domains in sorted id order (deterministic).
	var domains: Array = by_domain.keys()
	domains.sort_custom(MovementDomainRegistry.sort_ids)
	var batch: Array[UnitMover] = []
	var queries := []
	for domain: StringName in domains:
		if by_domain[domain] != null:
			batch.append_array(by_domain[domain].movers)
			queries.append_array(by_domain[domain].queries)
	if queries.is_empty():
		return
	# Same-domain routes: one backend find_paths call per domain, never a connector.
	var routes: Array = navigation.find_routes(queries)
	for index in batch.size():
		var route: Array = routes[index] if index < routes.size() else []
		batch[index].accept_path(route[0].path if not route.is_empty() else PackedVector2Array())


## The path batch of one domain this tick, empty: whether its backend can answer, and how many it may take.
func _open_queries(navigation: DomainNavigation, domain: StringName) -> Dictionary:
	var movers: Array[UnitMover] = []
	var entry := {"valid": false, "dimension": 0, "budget": DEFAULT_QUERY_BUDGET, "movers": movers, "queries": []}
	if navigation.validate_domain(domain) != DomainNavigation.Reason.OK:
		return entry
	var backend: Object = navigation.get_backend(domain)
	entry.valid = true
	entry.dimension = backend.get_dimension()
	var nav_profile: Variant = backend.get("Profile")
	if nav_profile is Resource and nav_profile.get("query_budget") != null:
		entry.budget = maxi(1, nav_profile.query_budget)
	return entry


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


func _step_group(index: int, group: Dictionary, backend: Node, walkability: Object, delta: float) -> void:
	if _attributes != null:
		var started := Time.get_ticks_usec()
		_update_limits(index, group, backend)
		_timings.gather += Time.get_ticks_usec() - started
	var profile: MovementProfile = group.profile
	var events: PackedInt32Array = _workspace.step_group(index, backend, walkability, obstacles,
		profile.max_speed, profile.waypoint_tolerance, profile.arrival_tolerance, profile.arrival_radius,
		profile.rest_speed, profile.stuck_window_ticks, profile.stuck_speed_fraction, profile.stuck_side_ticks,
		profile.facing_smoothing_ticks, delta)
	var phases: PackedInt64Array = _workspace.get_last_phase_timings_us()
	for k in _WORKSPACE_PHASES.size():
		_timings[_WORKSPACE_PHASES[k]] += phases[k]
	for k in range(0, events.size(), 2):
		var mover := _slot_movers[events[k]]
		match events[k + 1]:
			_EVENT_FINISHED:
				mover._finish_order()
			_EVENT_PASSIVE_STARTED:
				mover._queue_event([&"passive_started"])
			_EVENT_PASSIVE_FINISHED:
				mover._queue_event([&"passive_finished"])


## Hands the group's resolved limits (max speed and max acceleration per unit, and effective / profile
## speed) to the workspace, which keeps them. Reads them again only when the attribute set's revision or
## the group changed: otherwise no entity IDs are packed and resolve_limits is not called.
func _update_limits(index: int, group: Dictionary, backend: Node) -> void:
	var revision: int = _attributes.get_revision()
	if group.limits_revision == revision:
		return
	group.limits_revision = revision
	var entities := PackedInt64Array()
	for mover: UnitMover in group.movers:
		entities.append(mover.get_entity_id())
	var limits: PackedFloat32Array = backend.resolve_limits(entities)
	var scales := PackedFloat64Array()
	var profile_speed: float = group.profile.max_speed
	for k in range(0, limits.size(), 2):
		scales.append(limits[k] / profile_speed)
	_workspace.set_group_limits(index, limits, scales)


## Every group reads its limits again on the next step, and uses its profile's until then.
func _forget_limits() -> void:
	for index in _groups.size():
		_groups[index].limits_revision = -1
		_workspace.set_group_limits(index, PackedFloat32Array(), PackedFloat64Array())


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
	_forget_limits()


func _navigation_map(dimension: int) -> RID:
	var viewport := get_viewport()
	if viewport == null:
		return RID()
	if dimension == SpatialDimension.DIM_2D:
		var world_2d := viewport.find_world_2d()
		return world_2d.navigation_map if world_2d != null else RID()
	var world_3d := viewport.find_world_3d()
	return world_3d.navigation_map if world_3d != null else RID()
