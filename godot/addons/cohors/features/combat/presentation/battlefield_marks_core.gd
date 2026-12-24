class_name BattlefieldMarksCore
extends RefCounted
## The dimension-free half of BattlefieldMarks2D and BattlefieldMarks3D: what a destroyed entity leaves on
## the battlefield. Debris: a burst of pieces that fly out, land on the ground and fade. Ground marks: a
## scorch, crater or stain that fades much later. Pure presentation: no physics bodies, nothing that
## reaches navigation, vision or the simulation; it reads entities and the vision grid and nothing else.
##
## Driven by ENTITY_DESTROYED on the same E-04 channel as CombatFxCore. The entity's DebrisProfile (see
## `profile_of`) says what it leaves; an entity without one leaves nothing.
##
## Pools: `make_pools` asks the view for every node up front: `max_debris` bursts of `max_pieces` pieces
## each, and `max_marks` marks. The piece states live in packed arrays of the same size. A new burst or mark
## takes a free slot, or the oldest one when the pool is full; nothing is created during play. Piece motion
## uses this core's own RandomNumberGenerator, never the global one.
##
## Fog: the rule is CombatFxFog's, as in CombatFxCore. Debris and marks that start in a cell the local team
## does not see are hidden, and live debris is re-checked when the vision changes. A mark, once seen, stays
## shown while its cell is explored, so the battlefield keeps its history under the fog; a mark made in the
## fog shows the first time its cell is seen. That history is kept per observing team (teams 0 to 63), and
## every live burst and mark is re-checked when `vision.observing_team` changes.
##
## The view implements: `_marks_make(kind: int, index: int)`,
## `_marks_debris_start(index: int, profile: DebrisProfile, count: int)`,
## `_marks_debris_pose(index: int, piece: int, at: Vector3, height: float, axis: Vector3, angle: float, size: float)`,
## `_marks_mark_start(index: int, at: Vector3, angle: float, size: float, profile: DebrisProfile)`,
## `_marks_fade(kind: int, index: int, alpha: float)`, `_marks_stop(kind: int, index: int)` and
## `_marks_show(kind: int, index: int, shown: bool)`. Positions are in simulation space: x and z are the
## ground plane, y is height; `height` is a piece's height above its ground.

enum Kind { DEBRIS, MARK }

## Debris bursts alive at once.
var max_debris := 24
## Pieces per burst; a profile's `count` is clamped to it.
var max_pieces := 12
## Ground marks alive at once.
var max_marks := 64
## Downward acceleration of flying pieces, world units per second squared.
var gravity := 12.0
## Ground height when `ground_height` is not set.
var ground_y := 0.0
## Vector3 (simulation position) -> float, the ground height under it. Defaults to `ground_y`.
var ground_height: Callable
## entity Node -> DebrisProfile or null. Defaults to the entity's `debris_profile` property.
var profile_of: Callable
## Optional VisionManager; without it (or without its backend) everything shows.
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
## entity -> Vector3 in simulation space, or null. Defaults to the node's global position: Node3D as is,
## Node2D as (x, 0, y).
var position_of: Callable
## Seed of the piece motion and the mark angles.
var random_seed: int:
	set(value):
		random_seed = value
		_rng.seed = value

## One pooled burst or mark, allocated once by make_pools.
class Slot:
	## Effect time at which it ends; -1 when idle.
	var until := -1.0
	## Effect time at which it started.
	var born := 0.0
	## Start order, to find the oldest slot.
	var started := 0
	var team := -1
	var at := Vector3.ZERO
	var shown := false
	## Marks: bit t is set once team t saw it, so it stays for t while its cell is explored.
	var seen_by := 0
	## Effect time at which it starts to fade.
	var fade_at := 0.0
	var fade_seconds := 0.0
	## Debris: pieces in use, pieces still in the air, and the ground they land on.
	var count := 0
	var flying := 0
	var ground := 0.0

var _view: Object
var _channel: EventChannel
var _rng := RandomNumberGenerator.new()
var _time := 0.0
var _serial := 0
# The observing team the shown flags were computed for; -1 without vision.
var _observer := -1
# kind -> Array of Slot, preallocated by make_pools.
var _slots: Array[Array] = []
var _last: Array[int] = [-1, -1]
# Piece state, max_debris * max_pieces entries; burst b's pieces start at b * max_pieces.
var _pos := PackedVector3Array()
var _vel := PackedVector3Array()
var _axis := PackedVector3Array()
var _angle := PackedFloat32Array()
var _spin := PackedFloat32Array()
var _size := PackedFloat32Array()
# 1 once a piece lies on the ground.
var _landed := PackedByteArray()


func _init(view: Object) -> void:
	_view = view


## Preallocates every node through the view and every piece state. Call once, before play.
func make_pools() -> void:
	assert(_slots.is_empty(), "BattlefieldMarksCore.make_pools runs once")
	for kind in Kind.size():
		var slots := []
		for i in pool_size(kind):
			slots.append(Slot.new())
			_view._marks_make(kind, i)
		_slots.append(slots)
	var pieces := max_debris * max_pieces
	_pos.resize(pieces)
	_vel.resize(pieces)
	_axis.resize(pieces)
	_angle.resize(pieces)
	_spin.resize(pieces)
	_size.resize(pieces)
	_landed.resize(pieces)


func pool_size(kind: int) -> int:
	return max_debris if kind == Kind.DEBRIS else max_marks


## Slots of `kind` alive now.
func active_count(kind: int) -> int:
	var count := 0
	for i in _slots[kind].size():
		if is_active(kind, i):
			count += 1
	return count


func is_active(kind: int, index: int) -> bool:
	return (_slots[kind][index] as Slot).until > _time


func is_shown(kind: int, index: int) -> bool:
	return (_slots[kind][index] as Slot).shown


## The slot of `kind` started last, or -1.
func last_played(kind: int) -> int:
	return _last[kind]


## Pieces of debris burst `index` still in the air.
func flying_count(index: int) -> int:
	return (_slots[Kind.DEBRIS][index] as Slot).flying


## Position of `piece` of debris burst `index`, in simulation space.
func piece_position(index: int, piece: int) -> Vector3:
	return _pos[index * max_pieces + piece]


## Listens to `channel` for ENTITY_DESTROYED (see on_event). One channel at a time.
func bind_channel(channel: EventChannel) -> void:
	if _channel != null:
		_channel.unsubscribe(on_event)
	_channel = channel
	if _channel != null:
		_channel.subscribe(on_event)


## E-04: ENTITY_DESTROYED leaves the destroyed entity's debris and mark. Other events are ignored, so the
## presenter can listen on a shared channel.
func on_event(event: GameEvent) -> void:
	if event.name != GameEvents.ENTITY_DESTROYED:
		return
	var entity := _resolve(event.subject)
	var profile := _profile(entity)
	if profile == null:
		return
	var at: Variant = _position(entity)
	if at == null:
		return
	var team := _team_of(entity)
	burst(profile, team, at)
	mark(profile, team, at)


## Throws `profile`'s debris from `at` for `team`. Returns the slot, or -1 when the profile has no pieces.
func burst(profile: DebrisProfile, team: int, at: Vector3) -> int:
	var count := mini(profile.count, max_pieces)
	if count <= 0 or max_debris <= 0:
		return -1
	var index := _take(Kind.DEBRIS)
	var slot: Slot = _slots[Kind.DEBRIS][index]
	slot.count = count
	slot.flying = count
	slot.ground = _ground(at)
	_begin(slot, team, at, profile.debris_seconds, profile.debris_fade_seconds)
	_view._marks_debris_start(index, profile, count)
	var base := index * max_pieces
	for p in count:
		var i := base + p
		var heading := _rng.randf() * TAU
		var climb := deg_to_rad(_rng.randf_range(30.0, 75.0))
		var speed := profile.speed * _rng.randf_range(0.5, 1.0)
		_vel[i] = Vector3(cos(heading) * cos(climb), sin(climb), sin(heading) * cos(climb)) * speed
		_size[i] = profile.size * _rng.randf_range(0.6, 1.0)
		# Uniform over the start disc of radius `spread`; pieces fly outward from where they start.
		var offset := _size[i] + (profile.spread * sqrt(_rng.randf()) if profile.spread > 0.0 else 0.0)
		var lift := _rng.randf() * profile.start_height if profile.start_height > 0.0 else 0.0
		_pos[i] = Vector3(at.x + cos(heading) * offset, maxf(at.y, slot.ground + _size[i] * 0.5) + lift,
				at.z + sin(heading) * offset)
		_axis[i] = Vector3(_rng.randf() - 0.5, _rng.randf() - 0.5, _rng.randf() - 0.5).normalized()
		if _axis[i] == Vector3.ZERO:
			_axis[i] = Vector3.UP
		_angle[i] = _rng.randf() * TAU
		_spin[i] = _rng.randf_range(-10.0, 10.0)
		_landed[i] = 0
		_view._marks_debris_pose(index, p, _pos[i], _pos[i].y - slot.ground, _axis[i], _angle[i], _size[i])
	_last[Kind.DEBRIS] = index
	_apply_shown(Kind.DEBRIS, index)
	return index


## Leaves `profile`'s ground mark under `at` for `team`. Returns the slot, or -1 when the profile has none.
func mark(profile: DebrisProfile, team: int, at: Vector3) -> int:
	if profile.mark_size <= 0.0 or max_marks <= 0:
		return -1
	var index := _take(Kind.MARK)
	var slot: Slot = _slots[Kind.MARK][index]
	var ground := Vector3(at.x, _ground(at), at.z)
	_begin(slot, team, ground, profile.mark_seconds, profile.mark_fade_seconds)
	slot.seen_by = 0
	_view._marks_mark_start(index, ground, _rng.randf() * TAU, profile.mark_size * _rng.randf_range(0.85, 1.15),
			profile)
	_last[Kind.MARK] = index
	_apply_shown(Kind.MARK, index)
	return index


## Advances effect time: pieces in the air fly and land, and bursts and marks fade and end. Pieces on the
## ground and marks before their fade cost nothing.
func advance(delta: float) -> void:
	_time += delta
	# VisionManager emits no vision_changed when only its observing team changes: one int compare per frame.
	if vision != null and vision.observing_team != _observer:
		refresh_visibility()
	for kind in Kind.size():
		var slots: Array = _slots[kind]
		for index in slots.size():
			var slot: Slot = slots[index]
			if slot.until < 0.0:
				continue
			if slot.until <= _time:
				slot.until = -1.0
				_view._marks_stop(kind, index)
				continue
			if kind == Kind.DEBRIS and slot.flying > 0:
				_fly(index, slot, delta)
			if _time >= slot.fade_at:
				_view._marks_fade(kind, index, clampf((slot.until - _time) / maxf(slot.fade_seconds, 0.001), 0.0, 1.0))


## Re-checks every live burst and mark against the vision grid. Runs on vision changes of the local team.
func refresh_visibility() -> void:
	_observer = vision.observing_team if vision != null else -1
	for kind in _slots.size():
		for i in _slots[kind].size():
			if is_active(kind, i):
				_apply_shown(kind, i)


## Ends every burst and mark.
func clear() -> void:
	for kind in _slots.size():
		for i in _slots[kind].size():
			(_slots[kind][i] as Slot).until = -1.0
			_view._marks_stop(kind, i)


## Drops every subscription (the presenter node calls this on exit).
func release() -> void:
	vision = null
	bind_channel(null)


func _fly(index: int, slot: Slot, delta: float) -> void:
	var base := index * max_pieces
	for p in slot.count:
		var i := base + p
		if _landed[i] == 1:
			continue
		var rest := slot.ground + _size[i] * 0.5
		var velocity := _vel[i]
		velocity.y -= gravity * delta
		var at := _pos[i] + velocity * delta
		_angle[i] += _spin[i] * delta
		if at.y <= rest and velocity.y < 0.0:
			at.y = rest
			velocity = Vector3.ZERO
			_landed[i] = 1
			slot.flying -= 1
		_vel[i] = velocity
		_pos[i] = at
		_view._marks_debris_pose(index, p, at, at.y - slot.ground, _axis[i], _angle[i], _size[i])


func _begin(slot: Slot, team: int, at: Vector3, full_seconds: float, fade_seconds: float) -> void:
	_serial += 1
	slot.started = _serial
	slot.team = team
	slot.at = at
	slot.born = _time
	slot.fade_at = _time + full_seconds
	slot.fade_seconds = fade_seconds
	# A zero-length effect still lives one frame, so it is drawn once.
	slot.until = slot.fade_at + maxf(fade_seconds, 0.001)


func _take(kind: int) -> int:
	var oldest := 0
	var slots: Array = _slots[kind]
	for i in slots.size():
		if not is_active(kind, i):
			return i
		if (slots[i] as Slot).started < (slots[oldest] as Slot).started:
			oldest = i
	return oldest


func _apply_shown(kind: int, index: int) -> void:
	var slot: Slot = _slots[kind][index]
	var shown := CombatFxFog.is_seen(vision, slot.team, slot.at)
	if kind == Kind.MARK:
		var bit := 1 << clampi(vision.observing_team if vision != null else 0, 0, 63)
		shown = shown or ((slot.seen_by & bit) != 0 and CombatFxFog.is_explored(vision, slot.team, slot.at))
		if shown:
			slot.seen_by |= bit
	slot.shown = shown
	_view._marks_show(kind, index, shown)


func _on_vision_changed(batch: Dictionary) -> void:
	if vision != null and int(batch.get("team", -1)) == vision.observing_team:
		refresh_visibility()


func _ground(at: Vector3) -> float:
	return float(ground_height.call(at)) if ground_height.is_valid() else ground_y


func _profile(entity: Node) -> DebrisProfile:
	if entity == null:
		return null
	if profile_of.is_valid():
		return profile_of.call(entity) as DebrisProfile
	return entity.get("debris_profile") as DebrisProfile


func _resolve(id: int) -> Node:
	return CombatFxCore.find_entity(resolve, registry, id)


func _position(entity: Node) -> Variant:
	return CombatFxCore.place_entity(position_of, entity)


func _team_of(entity: Node) -> int:
	return CombatFxCore.team_of(entity)
