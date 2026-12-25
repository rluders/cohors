class_name CombatFxCore
extends RefCounted
## The dimension-free half of the combat effects presenters (CombatFx2D, CombatFx3D): pools, event
## handling, fog checks and damage smoke. Pure presentation: it reads entities and the vision grid and
## never touches health, damage or the simulation.
##
## Pools: `make_pools` asks the view for every effect node up front, `max_bursts` per burst kind and
## `max_smoke` smoke emitters. Playing an effect takes a free slot, or the oldest one when the pool is
## full, and the view restarts it; nothing is created during play.
##
## Fog: with `vision` set, an effect is placed on one vision cell. It is shown when the effect belongs
## to the local team (`vision.observing_team`) or the cell is visible to that team. The check is one
## O(1) VisionGrid lookup when the effect starts, and again for live effects when the vision reports a
## change for the local team; never per frame. The rule is CombatFxFog's, shared with BattlefieldMarksCore.
##
## The view (CombatFx2D or CombatFx3D) implements: `_fx_make(kind: int, index: int)`,
## `_fx_play(kind: int, index: int, at: Vector3, to: Vector3)`, `_fx_stop(kind: int, index: int)`,
## `_fx_show(kind: int, index: int, shown: bool)` and `_fx_move(kind: int, index: int, at: Vector3)`.
## Positions are in simulation space: x and z are the ground plane, y is height.
##
## Custom scenes (#376): a view may build a kind's slots from a game's PackedScene instead of its built-in
## look. The view instantiates it in `_fx_make` and drives it with `play_scene` / `stop_scene`; the pools,
## the fog and the events stay here.

enum Kind { MUZZLE, TRACER, IMPACT, DESTRUCTION, SMOKE }

## The pools that hold one-shot bursts, `max_bursts` slots each.
const BURST_KINDS: Array[int] = [Kind.MUZZLE, Kind.TRACER, Kind.IMPACT, Kind.DESTRUCTION]
## Default seconds a burst slot stays busy (it is reused or re-checked for fog while busy), per burst kind.
## Each presenter copies them into `durations`, which a game sets when its own scene runs longer.
const DURATIONS: Array[float] = [0.12, 0.08, 0.4, 1.2]
## Side in pixels of the soft particle texture (see soft_disc).
const SOFT_DISC_SIZE := 64

## Seconds a burst slot of each burst kind stays busy, in BURST_KINDS order. Set before play.
var durations: Array[float] = DURATIONS.duplicate()
## Slots per burst kind.
var max_bursts := 48
## Damage smoke emitters.
var max_smoke := 16
## Smoke plays on an entity whose health fraction is below this, while it is alive.
var smoke_threshold := 0.35
## The team whose effects always show when no vision is set (with vision: `vision.observing_team`).
var local_team := 0
## Optional VisionManager; without it (or without its backend) every effect shows.
var vision: VisionManager:
	set(value):
		if vision != null and vision.vision_changed.is_connected(_on_vision_changed):
			vision.vision_changed.disconnect(_on_vision_changed)
		vision = value
		if vision != null:
			vision.vision_changed.connect(_on_vision_changed)
		refresh_visibility()
## EntityId -> entity node (or null). Defaults to `registry.resolve` when a registry is set.
var resolve: Callable
## Optional EntityRegistry used by the default `resolve`.
var registry: EntityRegistry
## entity -> Vector3 in simulation space, or null. Defaults to the node's global position: Node3D as
## is, Node2D as (x, 0, y).
var position_of: Callable

## One pooled effect: its state, allocated once by make_pools.
class Slot:
	## Effect time at which a burst ends; -1 when idle. Smoke ignores it.
	var until := -1.0
	## Start order, to find the oldest slot.
	var started := 0
	var team := -1
	var at := Vector3.ZERO
	var shown := false
	## The smoking entity, EntityId.INVALID when idle. Bursts ignore it.
	var entity := EntityId.INVALID

var _view: Object
var _channel: EventChannel
# [emitter Object, signal name, Callable] per connection made by watch / bind_projectiles.
var _connections: Array[Array] = []
var _time := 0.0
var _serial := 0
# kind -> Array of Slot, preallocated by make_pools.
var _slots: Array[Array] = []
var _last: Array[int] = []
# EntityId -> smoke slot index.
var _smoke_of := {}


func _init(view: Object) -> void:
	_view = view


## Preallocates every effect node through the view. Call once, before play.
func make_pools() -> void:
	assert(_slots.is_empty(), "CombatFxCore.make_pools runs once")
	assert(durations.size() == BURST_KINDS.size(), "CombatFxCore.durations holds one value per burst kind")
	_last.resize(Kind.size())
	_last.fill(-1)
	for kind in Kind.size():
		var slots := []
		for i in pool_size(kind):
			slots.append(Slot.new())
			_view._fx_make(kind, i)
		_slots.append(slots)


func pool_size(kind: int) -> int:
	return max_smoke if kind == Kind.SMOKE else max_bursts


## Slots of `kind` playing now.
func active_count(kind: int) -> int:
	var count := 0
	for i in _slots[kind].size():
		if is_active(kind, i):
			count += 1
	return count


func is_active(kind: int, index: int) -> bool:
	var slot: Slot = _slots[kind][index]
	if kind == Kind.SMOKE:
		return slot.entity != EntityId.INVALID
	return slot.until > _time


func is_shown(kind: int, index: int) -> bool:
	return (_slots[kind][index] as Slot).shown


## The slot `kind` played last, or -1.
func last_played(kind: int) -> int:
	return _last[kind]


## The smoke slot on `entity_id`, or -1.
func smoke_slot_of(entity_id: int) -> int:
	return _smoke_of.get(entity_id, -1)


## Listens to `channel` for E-04 (see on_event). One channel at a time.
func bind_channel(channel: EventChannel) -> void:
	if _channel != null:
		_channel.unsubscribe(on_event)
	_channel = channel
	if _channel != null:
		_channel.subscribe(on_event)


## Plays the attack effects of `component`: a muzzle flash per launch for a ProjectileAttackComponent,
## a muzzle flash and a tracer per attack for a hitscan AttackComponent. Melee components play nothing
## here; their impacts come from DAMAGE_APPLIED.
func watch(component: AttackComponent) -> void:
	if component == null or component is MeleeAttackComponent:
		return
	if component is ProjectileAttackComponent:
		_connect(component, &"projectile_launched", func(_id: int) -> void: _attack_from(component.owner, null, false))
	else:
		_connect(component, &"attack_performed", func(target: Node, _applied: int) -> void:
			_attack_from(component.owner, target, true))


## Puffs on projectile misses from `presenter.effect` (see on_projectile_effect).
func bind_projectiles(presenter: ProjectilePresenter) -> void:
	if presenter != null:
		_connect(presenter, &"effect", on_projectile_effect)


## Plays one burst of `kind` at `at` (a tracer runs from `at` to `to`) for `team`. Returns the slot.
func play(kind: int, team: int, at: Vector3, to: Vector3 = Vector3.ZERO) -> int:
	var index := _take(kind)
	(_slots[kind][index] as Slot).until = _time + durations[kind]
	_start(kind, index, team, at, to)
	return index


## An attack fired: a muzzle flash at the attacker and, for a hitscan attack, a tracer to the target.
func on_attack(attacker_id: int, target_id: int, hitscan: bool) -> void:
	_attack_from(_resolve(attacker_id), _resolve(target_id), hitscan)


## E-04: impact sparks on DAMAGE_APPLIED (and smoke below the threshold), a burst on ENTITY_DESTROYED.
## Other events are ignored, so the presenter can listen on a shared channel.
func on_event(event: GameEvent) -> void:
	if event.name != GameEvents.DAMAGE_APPLIED and event.name != GameEvents.ENTITY_DESTROYED:
		return
	var entity := _resolve(event.subject)
	if event.name == GameEvents.ENTITY_DESTROYED:
		stop_smoke(event.subject)
	var at: Variant = _position(entity)
	if at == null:
		return
	if event.name == GameEvents.ENTITY_DESTROYED:
		play(Kind.DESTRUCTION, _team_of(entity), at)
		return
	play(Kind.IMPACT, _team_of(entity), at)
	var health := BaseComponent.find_on(entity, DamageableComponent) as DamageableComponent
	if health != null and health.is_alive() and _fraction(health) < smoke_threshold:
		start_smoke(event.subject)


## A projectile ended (ProjectilePresenter.effect). Hits are left to DAMAGE_APPLIED; a miss ("timeout",
## "target_lost", "target_layer") puffs at the projectile, owned by its source's team.
func on_projectile_effect(outcome: String, at: Vector3, event: Dictionary) -> void:
	if outcome == "hit":
		return
	play(Kind.IMPACT, _team_of(_resolve(int(event.get("source", EntityId.INVALID)))), at)


## Starts looping smoke on `entity_id` (no-op when it already smokes or cannot be placed). Returns the
## slot or -1.
func start_smoke(entity_id: int) -> int:
	if max_smoke <= 0:
		return -1
	if _smoke_of.has(entity_id):
		return _smoke_of[entity_id]
	var entity := _resolve(entity_id)
	var at: Variant = _position(entity)
	if at == null:
		return -1
	var index := _take(Kind.SMOKE)
	var slot: Slot = _slots[Kind.SMOKE][index]
	if slot.entity != EntityId.INVALID:
		_smoke_of.erase(slot.entity)
	slot.entity = entity_id
	_smoke_of[entity_id] = index
	_start(Kind.SMOKE, index, _team_of(entity), at, Vector3.ZERO)
	return index


func stop_smoke(entity_id: int) -> void:
	var index: int = _smoke_of.get(entity_id, -1)
	if index < 0:
		return
	_smoke_of.erase(entity_id)
	(_slots[Kind.SMOKE][index] as Slot).entity = EntityId.INVALID
	_view._fx_stop(Kind.SMOKE, index)


## Advances effect time. Bursts expire; smoke follows its entity and stops when the entity is gone,
## dead, or back at or above the threshold (repair emits no event, so this is read here, at most
## `max_smoke` entities per call).
func advance(delta: float) -> void:
	_time += delta
	for kind in BURST_KINDS:
		var slots: Array = _slots[kind]
		for i in slots.size():
			var slot: Slot = slots[i]
			if slot.until >= 0.0 and slot.until <= _time:
				slot.until = -1.0
				_view._fx_stop(kind, i)
	for i in max_smoke:
		var slot: Slot = _slots[Kind.SMOKE][i]
		var id := slot.entity
		if id == EntityId.INVALID:
			continue
		var entity := _resolve(id)
		var health := BaseComponent.find_on(entity, DamageableComponent) as DamageableComponent \
				if entity != null and entity.is_inside_tree() else null
		var at: Variant = _position(entity) if health != null else null
		if at == null or not health.is_alive() or _fraction(health) >= smoke_threshold:
			stop_smoke(id)
		elif at != slot.at:
			slot.at = at
			_view._fx_move(Kind.SMOKE, i, at)


## Re-checks every live effect against the vision grid. Runs on vision changes of the local team.
func refresh_visibility() -> void:
	for kind in _slots.size():
		for i in _slots[kind].size():
			if is_active(kind, i):
				_apply_shown(kind, i)


## Stops every effect.
func clear() -> void:
	for kind in _slots.size():
		for i in _slots[kind].size():
			var slot: Slot = _slots[kind][i]
			slot.until = -1.0
			slot.entity = EntityId.INVALID
			_view._fx_stop(kind, i)
	_smoke_of.clear()


## Drops every subscription and connection (the presenter node calls this on exit).
func release() -> void:
	vision = null
	bind_channel(null)
	for c in _connections:
		if is_instance_valid(c[0]) and (c[0] as Object).is_connected(c[1], c[2]):
			(c[0] as Object).disconnect(c[1], c[2])
	_connections.clear()


func _connect(emitter: Object, signal_name: StringName, callable: Callable) -> void:
	emitter.connect(signal_name, callable)
	_connections.append([emitter, signal_name, callable])


func _attack_from(attacker: Node, target: Node, hitscan: bool) -> void:
	var from: Variant = _position(attacker)
	if from == null:
		return
	var team := _team_of(attacker)
	play(Kind.MUZZLE, team, from)
	if hitscan:
		var to: Variant = _position(target)
		if to != null:
			play(Kind.TRACER, team, from, to)


## An evenly spaced colour ramp for an emitter, built once per pool when the view makes its nodes. The
## last colour's alpha is forced to 0, so particles fade out instead of popping at the end of their life.
static func ramp(colors: Array) -> Gradient:
	var offsets := PackedFloat32Array()
	for i in colors.size():
		offsets.append(float(i) / float(maxi(colors.size() - 1, 1)))
	var faded := PackedColorArray(colors)
	if not faded.is_empty():
		faded[faded.size() - 1].a = 0.0
	var gradient := Gradient.new()
	gradient.offsets = offsets
	gradient.colors = faded
	return gradient


## The soft round particle texture: a white SOFT_DISC_SIZE square whose alpha falls off radially from 1 at
## the centre to 0 at the rim, generated in memory (no asset). A view builds one when it makes its pools
## and shares it across all its sparks, fire and smoke emitters; the colour ramps tint it.
static func soft_disc() -> GradientTexture2D:
	var falloff := Gradient.new()
	falloff.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	falloff.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.6), Color(1, 1, 1, 0)])
	var texture := GradientTexture2D.new()
	texture.gradient = falloff
	texture.width = SOFT_DISC_SIZE
	texture.height = SOFT_DISC_SIZE
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	return texture


## The particle nodes (CPU or GPU, 2D or 3D) of a custom effect scene: `root` itself and everything below
## it. A view collects them once, when it instantiates the scene for a slot, and passes them to
## play_scene and stop_scene.
static func particles_in(root: Node) -> Array[Node]:
	var found: Array[Node] = []
	if _is_particles(root):
		found.append(root)
	for node in root.find_children("*", "", true, false):
		if _is_particles(node):
			found.append(node)
	return found


## Plays a custom effect scene: `root.play()` when the root has it, otherwise every node of `particles`
## restarts.
static func play_scene(root: Node, particles: Array[Node]) -> void:
	if root.has_method(&"play"):
		root.call(&"play")
		return
	for node in particles:
		node.call(&"restart")


## Stops a custom effect scene: `root.stop()` when the root has it, otherwise every node of `particles`
## stops emitting (live particles finish their life).
static func stop_scene(root: Node, particles: Array[Node]) -> void:
	if root.has_method(&"stop"):
		root.call(&"stop")
		return
	for node in particles:
		node.set(&"emitting", false)


static func _is_particles(node: Node) -> bool:
	return node is GPUParticles3D or node is CPUParticles3D or node is GPUParticles2D or node is CPUParticles2D


func _take(kind: int) -> int:
	var oldest := 0
	for i in pool_size(kind):
		if not is_active(kind, i):
			return i
		if (_slots[kind][i] as Slot).started < (_slots[kind][oldest] as Slot).started:
			oldest = i
	return oldest


func _start(kind: int, index: int, team: int, at: Vector3, to: Vector3) -> void:
	_serial += 1
	var slot: Slot = _slots[kind][index]
	slot.started = _serial
	slot.team = team
	slot.at = at
	_last[kind] = index
	_view._fx_play(kind, index, at, to)
	_apply_shown(kind, index)


func _apply_shown(kind: int, index: int) -> void:
	var slot: Slot = _slots[kind][index]
	slot.shown = CombatFxFog.is_seen(vision, slot.team, slot.at)
	_view._fx_show(kind, index, slot.shown)


func _on_vision_changed(batch: Dictionary) -> void:
	if vision != null and int(batch.get("team", -1)) == vision.observing_team:
		refresh_visibility()


func _resolve(id: int) -> Node:
	return find_entity(resolve, registry, id)


func _position(entity: Node) -> Variant:
	return place_entity(position_of, entity)


func _team_of(entity: Node) -> int:
	return team_of(entity)


## The entity node of `id` through `resolve` (EntityId -> node), else `registry`; null when it is gone.
## Shared with BattlefieldMarksCore.
static func find_entity(resolve: Callable, registry: EntityRegistry, id: int) -> Node:
	if not EntityId.is_valid(id):
		return null
	var found: Object = null
	if resolve.is_valid():
		found = resolve.call(id)
	elif registry != null:
		found = registry.resolve(id)
	return found as Node if is_instance_valid(found) else null


## The simulation position of `entity` through `position_of`, else its global position (Node2D as
## (x, 0, y)); null when it cannot be placed. Shared with BattlefieldMarksCore.
static func place_entity(position_of: Callable, entity: Node) -> Variant:
	if entity == null:
		return null
	if position_of.is_valid():
		return position_of.call(entity)
	if entity is Node3D and entity.is_inside_tree():
		return (entity as Node3D).global_position
	if entity is Node2D and entity.is_inside_tree():
		var p := (entity as Node2D).global_position
		return Vector3(p.x, 0.0, p.y)
	return null


## The `team` of `entity`, or -1.
static func team_of(entity: Node) -> int:
	return int(entity.get("team")) if entity != null and entity.get("team") != null else -1


func _fraction(health: DamageableComponent) -> float:
	return float(health.current_health) / float(maxi(health.max_health, 1))
