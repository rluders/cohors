extends RefCounted
## Battlefield marks benchmark (#377): what BattlefieldMarks3D costs while DEATHS_PER_SECOND entities are
## destroyed every second, without pause. Each death is one ENTITY_DESTROYED on the combat channel; the
## entity's DebrisProfile throws PIECES pieces and leaves one ground mark. At this rate the pools stay full
## (the oldest burst and mark are reused), so every tick is the worst case. The entities are never removed:
## the presenter only reads them.
##
## Per tick (a fixed STEP of 1/60 s): marks_events (usec) is the ENTITY_DESTROYED emits of the tick through
## the channel (the presenter's on_event: debris start and mark start), marks_advance (usec) is one
## `core.advance(STEP)` (flying pieces, fades, ends), marks_total their sum. The manifest has the deaths, the
## pool sizes, the node count before and after (it must not grow), and `event_usec_per_death`: the summed
## marks_events time divided by the deaths, over every tick of the run (warm-up included). Headless, so no GPU
## time. Local only.

const DEATHS_PER_SECOND := 50
const STEP := 1.0 / 60.0
const ENTITIES := 200
const MAP_SIZE := 100.0
const PIECES := 12


class Wreck extends Node3D:
	var team := 1
	var debris_profile: DebrisProfile


var _root: Node
var _presenter: Node
var _channel: EventChannel
var _entities := {}
var _events: Array[GameEvent] = []
var _rng := RandomNumberGenerator.new()
var _acc := 0.0
var _deaths := 0
var _event_usec := 0
var _tick := 0
var _nodes_before := 0
var _timings := {}
var _manifest := {}


func get_id() -> String:
	return "battlefield_marks_3d"


func get_dimension() -> String:
	return "3d"


func get_unit_count() -> int:
	return ENTITIES


func setup(root: Node, seed: int) -> String:
	_root = root
	_rng.seed = seed
	_acc = 0.0
	_deaths = 0
	_event_usec = 0
	_tick = 0
	_manifest = {}
	_channel = EventChannel.new()
	_channel.domain = &"combat"
	var profile := DebrisProfile.new()
	profile.count = PIECES
	_setup_view(root)
	_presenter = _make_presenter()
	_presenter.combat_channel = _channel
	root.add_child(_presenter)
	# The scenario advances the presenter itself, once per tick, so the timing is exact.
	_presenter.set_process(false)
	_presenter.core.random_seed = seed
	_presenter.core.resolve = func(id: int) -> Object: return _entities.get(id)
	for i in ENTITIES:
		var id := EntityId.pack(i + 1, 1)
		var entity := _make_entity(Vector3(_rng.randf() * MAP_SIZE, 0.5, _rng.randf() * MAP_SIZE))
		entity.set("debris_profile", profile)
		root.add_child(entity)
		_entities[id] = entity
		_events.append(GameEvent.create(GameEvents.ENTITY_DESTROYED, id))
	_nodes_before = _presenter.find_children("*", "", true, false).size()
	return ""


func tick() -> String:
	_tick += 1
	_acc += DEATHS_PER_SECOND * STEP
	var started := Time.get_ticks_usec()
	while _acc >= 1.0:
		_acc -= 1.0
		_channel.emit(_events[_deaths % _events.size()])
		_deaths += 1
	var emitted := Time.get_ticks_usec()
	_event_usec += emitted - started
	_presenter.core.advance(STEP)
	var advanced := Time.get_ticks_usec()
	_timings = {"marks_events": emitted - started, "marks_advance": advanced - emitted, "marks_total": advanced - started}
	return ""


func get_system_timings() -> Dictionary:
	return _timings


## The harness reads the manifest after teardown, so teardown captures it.
func get_manifest() -> Dictionary:
	return _manifest if not _manifest.is_empty() else _build_manifest()


func teardown() -> void:
	_manifest = _build_manifest()
	_entities.clear()
	_events.clear()
	_presenter = null
	_root = null


func _build_manifest() -> Dictionary:
	var manifest := {"deaths_per_second": DEATHS_PER_SECOND, "step": STEP, "pieces_per_burst": PIECES,
		"ticks": _tick, "deaths": _deaths, "nodes_before": _nodes_before,
		"event_usec_per_death": snappedf(float(_event_usec) / maxf(_deaths, 1), 0.01)}
	if _presenter != null and is_instance_valid(_presenter):
		manifest["max_debris"] = _presenter.max_debris
		manifest["max_pieces"] = _presenter.max_pieces
		manifest["max_marks"] = _presenter.max_marks
		manifest["nodes_after"] = _presenter.find_children("*", "", true, false).size()
		manifest["active_debris"] = _presenter.core.active_count(BattlefieldMarksCore.Kind.DEBRIS)
		manifest["active_marks"] = _presenter.core.active_count(BattlefieldMarksCore.Kind.MARK)
	return manifest


func _setup_view(root: Node) -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.look_at_from_position(Vector3(MAP_SIZE * 0.5, MAP_SIZE * 0.9, MAP_SIZE * 0.5 + 0.01),
		Vector3(MAP_SIZE * 0.5, 0, MAP_SIZE * 0.5))
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(MAP_SIZE, MAP_SIZE)
	ground.mesh = plane
	ground.position = Vector3(MAP_SIZE * 0.5, 0, MAP_SIZE * 0.5)
	root.add_child(ground)


func _make_presenter() -> Node:
	return BattlefieldMarks3D.new()


func _make_entity(at: Vector3) -> Node:
	var wreck := Wreck.new()
	wreck.position = at
	return wreck
