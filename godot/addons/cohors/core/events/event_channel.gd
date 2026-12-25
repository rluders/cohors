@icon("res://addons/cohors/icons/event_channel.svg")
class_name EventChannel
extends Resource
## EventChannel (C-04, M1-04): a Resource asset that unrelated nodes emit to and listen on, so
## modules never reference each other. One channel per domain; there is no global bus and no
## autoload. Save a channel as a .tres and assign it in the inspector on both sides.
##
## Listen in code with subscribe(callable), or connect `event_emitted` in the editor. Delivery is
## synchronous, in subscription order, then the signal. Subscriptions are runtime state and are not
## saved with the Resource. Callables whose object was freed are dropped before every emit, so the
## channel never keeps a freed Node.

## Emitted after code subscribers have run, for editor-wired listeners.
signal event_emitted(event: GameEvent)

## The domain this channel carries, e.g. &"selection" (see GameEvents.DOMAINS). Informational.
@export var domain: StringName
## Warn when an event is emitted and nothing listens.
@export var warn_without_listeners := true

var _subscribers: Array[Callable] = []


## Adds a listener that receives the GameEvent. Returns false (and warns) when it was already
## subscribed or is not valid; subscribing twice never delivers twice.
func subscribe(listener: Callable) -> bool:
	if not listener.is_valid():
		push_warning("EventChannel %s: cannot subscribe an invalid callable" % _label())
		return false
	if _subscribers.has(listener):
		push_warning("EventChannel %s: %s is already subscribed" % [_label(), listener])
		return false
	_subscribers.append(listener)
	return true


## Removes a listener. Returns false when it was not subscribed; never errors.
func unsubscribe(listener: Callable) -> bool:
	if not _subscribers.has(listener):
		return false
	_subscribers.erase(listener)
	return true


func is_subscribed(listener: Callable) -> bool:
	return _subscribers.has(listener)


func subscriber_count() -> int:
	_prune()
	return _subscribers.size()


## Validates and delivers `event`. A malformed event is rejected with push_error and returns false.
func emit(event: GameEvent) -> bool:
	if event == null:
		push_error("EventChannel %s: cannot emit null" % _label())
		return false
	var problem := event.validate()
	if not problem.is_empty():
		push_error("EventChannel %s: rejected event: %s" % [_label(), problem])
		return false
	_prune()
	if warn_without_listeners and _subscribers.is_empty() and event_emitted.get_connections().is_empty():
		push_warning("EventChannel %s: %s emitted with no listeners" % [_label(), event.name])
	for listener in _subscribers.duplicate():
		if listener.is_valid():
			listener.call(event)
	event_emitted.emit(event)
	return true


func _prune() -> void:
	_subscribers.assign(_subscribers.filter(func(listener: Callable) -> bool: return listener.is_valid()))


func _label() -> String:
	if not domain.is_empty():
		return String(domain)
	return resource_path if not resource_path.is_empty() else "<unsaved>"
