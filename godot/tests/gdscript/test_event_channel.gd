extends GdUnitTestSuite
## M1-04: GameEvent, GameEvents, and EventChannel (C-04; E-01..E-03 definitions).

const SAVE_PATH := "user://test_event_channel.tres"

var received: Array[GameEvent] = []


class Listener extends Node:
	var events: Array[GameEvent] = []

	func on_event(event: GameEvent) -> void:
		events.append(event)


func before_test() -> void:
	received.clear()


func _record(event: GameEvent) -> void:
	received.append(event)


func _spawned(index: int = 3) -> GameEvent:
	return GameEvent.create(GameEvents.ENTITY_SPAWNED, EntityId.pack(index, 1), EntityId.INVALID, Vector3(1, 0, 2))


func test_unrelated_emitter_reaches_a_listener() -> void:
	var channel := EventChannel.new()
	var listener: Listener = auto_free(Listener.new())
	assert_bool(channel.subscribe(listener.on_event)).is_true()
	# The emitter only knows the channel, not the listener.
	var emitter: Node = auto_free(Node.new())
	emitter.set_meta("channel", channel)
	assert_bool((emitter.get_meta("channel") as EventChannel).emit(_spawned())).is_true()
	assert_int(listener.events.size()).is_equal(1)
	assert_str(listener.events[0].name).is_equal(GameEvents.ENTITY_SPAWNED)
	assert_int(listener.events[0].subject).is_equal(EntityId.pack(3, 1))
	assert_vector(listener.events[0].target).is_equal(Vector3(1, 0, 2))


func test_subscribe_and_unsubscribe_are_idempotent() -> void:
	var channel := EventChannel.new()
	assert_bool(channel.subscribe(_record)).is_true()
	assert_bool(channel.subscribe(_record)).is_false()
	assert_int(channel.subscriber_count()).is_equal(1)
	channel.emit(_spawned())
	assert_int(received.size()).is_equal(1)
	assert_bool(channel.unsubscribe(_record)).is_true()
	assert_bool(channel.unsubscribe(_record)).is_false()
	channel.warn_without_listeners = false
	channel.emit(_spawned())
	assert_int(received.size()).is_equal(1)
	assert_bool(channel.subscribe(Callable())).is_false()


func test_editor_wired_signal_receives_after_subscribers() -> void:
	var channel := EventChannel.new()
	var order: Array[String] = []
	channel.subscribe(func(_event: GameEvent) -> void: order.append("subscriber"))
	channel.event_emitted.connect(func(_event: GameEvent) -> void: order.append("signal"))
	channel.emit(_spawned())
	assert_array(order).contains_exactly(["subscriber", "signal"])


func test_freed_listeners_are_dropped() -> void:
	var channel := EventChannel.new()
	var listener := Listener.new()
	channel.subscribe(listener.on_event)
	listener.free()
	assert_int(channel.subscriber_count()).is_equal(0)
	channel.warn_without_listeners = false
	assert_bool(channel.emit(_spawned())).is_true()


func test_malformed_events_are_rejected() -> void:
	var channel := EventChannel.new()
	channel.subscribe(_record)
	var cases: Array[GameEvent] = [
		GameEvent.create(&""),
		GameEvent.create(GameEvents.ENTITY_SPAWNED),
		GameEvent.create(GameEvents.ENTITY_SELECTED, EntityId.pack(4, 0)),
		GameEvent.create(GameEvents.ORDER_ISSUED, EntityId.pack(1, 1), EntityId.pack(EntityId.INVALID_INDEX, 3)),
		GameEvent.create(GameEvents.SELECTION_CHANGED),
		GameEvent.create(GameEvents.ORDER_FAILED, EntityId.pack(1, 1)),
		GameEvent.create(&"custom_event", EntityId.INVALID, EntityId.INVALID, null, {1: "numeric key"}),
	]
	for event in cases:
		assert_str(event.validate()).override_failure_message("expected %s to be rejected" % event.name).is_not_empty()
		assert_bool(channel.emit(event)).is_false()
	assert_bool(channel.emit(null)).is_false()
	assert_int(received.size()).is_equal(0)


func test_well_formed_events_of_every_domain_pass() -> void:
	var id := EntityId.pack(7, 2)
	var events: Array[GameEvent] = [
		GameEvent.create(GameEvents.ENTITY_SPAWNED, id),
		GameEvent.create(GameEvents.ENTITY_DESPAWNED, id),
		GameEvent.create(GameEvents.ENTITY_SELECTED, id),
		GameEvent.create(GameEvents.ENTITY_DESELECTED, id),
		GameEvent.create(GameEvents.SELECTION_CHANGED, EntityId.INVALID, EntityId.INVALID, null, {"selected": [id]}),
		GameEvent.create(GameEvents.ORDER_ISSUED, id, EntityId.INVALID, Vector2(5, 5), {"command": &"move"}),
		GameEvent.create(GameEvents.ORDER_COMPLETED, id),
		GameEvent.create(GameEvents.ORDER_QUEUED, id),
		GameEvent.create(GameEvents.ORDER_STARTED, id),
		GameEvent.create(GameEvents.ORDER_EXECUTION_FAILED, id, EntityId.INVALID, null, {"reason": "unroutable"}),
		GameEvent.create(GameEvents.ORDER_CANCELLED, id, EntityId.INVALID, null, {"reason": "stopped"}),
		GameEvent.create(GameEvents.ORDER_FAILED, id, EntityId.INVALID, null, {"reason": "unreachable"}),
		GameEvent.create(GameEvents.DAMAGE_APPLIED, id, EntityId.INVALID, null, {"amount": 5}),
		GameEvent.create(GameEvents.ENTITY_DESTROYED, id),
		GameEvent.create(GameEvents.ENTITY_DOWNED, id),
		GameEvent.create(GameEvents.ENTITY_RESCUED, id, EntityId.INVALID, null, {"health": 25}),
		GameEvent.create(GameEvents.MAX_HEALTH_CHANGED, id, EntityId.INVALID, null, {"max_health": 150, "current_health": 75, "previous_max_health": 100, "previous_health": 50}),
		GameEvent.create(GameEvents.POPULATION_CHANGED, EntityId.INVALID, EntityId.INVALID, null, {"team": 0, "used": 3, "capacity": 10}),
		GameEvent.create(GameEvents.STOCK_CHANGED, EntityId.INVALID, EntityId.INVALID, null, {"team": 0, "type": "gold", "amount": 20, "delta": -5}),
		GameEvent.create(GameEvents.PRODUCTION_BLOCKED, id, EntityId.INVALID, null, {"kind": "unit"}),
		GameEvent.create(&"my_custom_event"),
	]
	for event in events:
		assert_str(event.validate()).override_failure_message("%s: %s" % [event.name, event.validate()]).is_empty()
	assert_str(GameEvent.create(GameEvents.POPULATION_CHANGED).validate()).is_not_empty()
	assert_str(GameEvent.create(GameEvents.MAX_HEALTH_CHANGED, id).validate()).is_not_empty()
	assert_str(GameEvent.create(GameEvents.MAX_HEALTH_CHANGED, id, EntityId.INVALID, null,
		{"max_health": 150, "current_health": 75}).validate()).is_not_empty()
	assert_str(GameEvent.create(GameEvents.STOCK_CHANGED).validate()).is_not_empty()
	assert_str(GameEvent.create(GameEvents.STOCK_CHANGED, EntityId.INVALID, EntityId.INVALID, null,
		{"team": 0, "type": "gold", "amount": 20, "delta": 0}).validate()).is_not_empty()
	assert_int(GameEvents.all().size()).is_equal(37)


func test_channel_saves_and_loads_as_a_resource() -> void:
	var channel := EventChannel.new()
	channel.domain = &"selection"
	channel.warn_without_listeners = false
	channel.subscribe(_record)
	assert_int(ResourceSaver.save(channel, SAVE_PATH)).is_equal(OK)
	var loaded: EventChannel = ResourceLoader.load(SAVE_PATH, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_object(loaded).is_instanceof(EventChannel)
	assert_str(loaded.domain).is_equal(&"selection")
	assert_bool(loaded.warn_without_listeners).is_false()
	# Subscriptions are runtime state, not saved.
	assert_int(loaded.subscriber_count()).is_equal(0)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH))


func test_events_save_and_load_as_resources() -> void:
	var event := GameEvent.create(GameEvents.ORDER_ISSUED, EntityId.pack(9, EntityId.MAX_GENERATION), EntityId.INVALID, Vector3(1, 2, 3), {"command": &"move"})
	var path := "user://test_game_event.tres"
	assert_int(ResourceSaver.save(event, path)).is_equal(OK)
	var loaded: GameEvent = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	assert_int(loaded.subject).is_equal(event.subject)
	assert_vector(loaded.target).is_equal(Vector3(1, 2, 3))
	assert_str(loaded.validate()).is_empty()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
