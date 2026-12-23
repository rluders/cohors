class_name RouteMarkers
extends RefCounted
## Route markers (#311): the routes of the selected simulated units, read from
## SimulationFacade.get_orders(id): the active order, then the pending ones in execution order. Each
## route starts at the unit's position and goes through every order target; waypoint k (from 1) is
## the k-th order. The presenters RouteMarkers2D and RouteMarkers3D draw it. Each waypoint keeps the kind of
## its order (#340), so the presenters draw attack-move legs (the segment that leads to an attack-move
## target, and its marker) in their own colour. A hold order has no target and adds no waypoint.
##
## The model is event-driven, never per frame: SELECTION_CHANGED on the selection channel, and
## ORDER_QUEUED, ORDER_STARTED, ORDER_COMPLETED, ORDER_EXECUTION_FAILED and ORDER_CANCELLED of a
## selected unit on the order channel, ask for a refresh. Refreshes are deferred and merged, so a tick
## that changes thousands of orders rebuilds the routes once. Only the first `max_routes` selected units
## are read, so selecting every unit costs `max_routes` get_orders calls per refresh, not one per unit.
## Between refreshes the units walk: update_starts() moves only the route starts to the units' current
## positions with one get_positions call, and the presenters call it every frame while routes are shown.
##
## Rally points (#344): set_rally(producer_id, route) holds a producer's rally route (what
## ProductionComponent.rally_route() returns); while that producer is selected its route is drawn after
## the unit routes, with the same waypoint marker. It needs no simulation and its start never moves.

## Emitted after every refresh, with the new routes in `routes`.
signal changed

## The order events that change a route.
const ORDER_EVENTS: Array[StringName] = [GameEvents.ORDER_QUEUED, GameEvents.ORDER_STARTED,
	GameEvents.ORDER_COMPLETED, GameEvents.ORDER_EXECUTION_FAILED, GameEvents.ORDER_CANCELLED]

## Where the orders come from; without one there are no routes.
var simulation: SimulationFacade
## Most selected units whose routes are read, in selection order.
var max_routes := 64
## One entry per selected unit with orders, in selection order: {"id": int, "start": Vector2,
## "waypoints": PackedVector2Array, "kinds": PackedInt32Array}, on the simulation plane ((x, z) in 3D).
## `kinds` holds the SimulationFacade.ORDER_KIND_* of each waypoint's order (MOVE for a rally route).
var routes: Array[Dictionary] = []

var _selected: Array[int] = []
var _selected_set := {}
var _selection_events: EventChannel
var _order_events: EventChannel
var _refresh_pending := false
## The ids of the simulated routes at the front of `routes`, in the same order, for update_starts().
var _route_ids := PackedInt64Array()
## Producer id -> rally route ({"id", "start", "waypoints"}).
var _rallies := {}


## Subscribes to the selection (E-02) and order (E-03) channels; either may be null. Replaces an
## earlier binding.
func bind(selection_events: EventChannel, order_events: EventChannel) -> void:
	unbind()
	_selection_events = selection_events
	_order_events = order_events
	if _selection_events != null:
		_selection_events.subscribe(_on_selection_event)
	if _order_events != null:
		_order_events.subscribe(_on_order_event)


func unbind() -> void:
	if _selection_events != null:
		_selection_events.unsubscribe(_on_selection_event)
	if _order_events != null:
		_order_events.unsubscribe(_on_order_event)
	_selection_events = null
	_order_events = null


## The units whose routes are drawn, in selection order (what SELECTION_CHANGED does); refreshes later.
func set_selection(ids: Array[int]) -> void:
	_selected = ids.duplicate()
	_selected_set.clear()
	for id in _selected:
		_selected_set[id] = true
	request_refresh()


func get_selection() -> Array[int]:
	return _selected.duplicate()


## Asks for one refresh at the end of the frame; more requests before it run it once.
func request_refresh() -> void:
	if _refresh_pending:
		return
	_refresh_pending = true
	_deferred_refresh.call_deferred()


## Holds `route` as the rally route of `producer_id` (ProductionComponent.rally_route()); an empty route
## clears it. Refreshes later.
func set_rally(producer_id: int, route: Dictionary) -> void:
	if route.is_empty() or (route.get("waypoints", PackedVector2Array()) as PackedVector2Array).is_empty():
		_rallies.erase(producer_id)
	else:
		_rallies[producer_id] = {"id": producer_id, "start": route.get("start", Vector2.ZERO),
			"waypoints": PackedVector2Array(route["waypoints"])}
	request_refresh()


func clear_rally(producer_id: int) -> void:
	set_rally(producer_id, {})


## Rebuilds `routes` now from the simulation and the rally routes, and emits `changed`.
func refresh() -> void:
	_refresh_pending = false
	routes.clear()
	_route_ids.clear()
	if simulation != null and not _selected.is_empty():
		var ids := PackedInt64Array(_selected.slice(0, max_routes))
		var positions := simulation.get_positions(ids)
		for i in ids.size():
			if positions[i] == Vector2.INF:
				continue
			var waypoints := PackedVector2Array()
			var kinds := PackedInt32Array()
			for order in simulation.get_orders(ids[i]):
				if order["kind"] == SimulationFacade.ORDER_KIND_HOLD:
					continue
				waypoints.append(order["target"])
				kinds.append(order["kind"])
			if waypoints.is_empty():
				continue
			routes.append({"id": ids[i], "start": positions[i], "waypoints": waypoints, "kinds": kinds})
			_route_ids.append(ids[i])
	for id in _selected.slice(0, max_routes):
		if _rallies.has(id):
			var rally: Dictionary = _rallies[id]
			var rally_waypoints := (rally["waypoints"] as PackedVector2Array).duplicate()
			var rally_kinds := PackedInt32Array()
			rally_kinds.resize(rally_waypoints.size())
			rally_kinds.fill(SimulationFacade.ORDER_KIND_MOVE)
			routes.append({"id": id, "start": rally["start"], "waypoints": rally_waypoints, "kinds": rally_kinds})
	changed.emit()


## Moves each route's start to its unit's current position with one get_positions call for the drawn
## ids; the waypoints stay as the last refresh left them. True when a start moved. Without routes or a
## simulation it does nothing and reads nothing. A unit that became stale keeps its last start until
## the next refresh drops it.
func update_starts() -> bool:
	if _route_ids.is_empty() or simulation == null:
		return false
	var positions := simulation.get_positions(_route_ids)
	var moved := false
	for i in mini(_route_ids.size(), positions.size()):
		var position := positions[i]
		if position == Vector2.INF or position == routes[i]["start"]:
			continue
		routes[i]["start"] = position
		moved = true
	return moved


## True when waypoint `index` of `route` (and the segment that leads to it) belongs to an attack-move order.
static func is_attack_move(route: Dictionary, index: int) -> bool:
	var kinds: PackedInt32Array = route.get("kinds", PackedInt32Array())
	return index < kinds.size() and kinds[index] == SimulationFacade.ORDER_KIND_ATTACK_MOVE


## Waypoint markers in all routes.
func marker_count() -> int:
	var count := 0
	for route in routes:
		count += (route["waypoints"] as PackedVector2Array).size()
	return count


func _deferred_refresh() -> void:
	if _refresh_pending:
		refresh()


func _on_selection_event(event: GameEvent) -> void:
	if event.name != GameEvents.SELECTION_CHANGED:
		return
	var ids: Array[int] = []
	ids.assign(event.payload.get("selected", []))
	set_selection(ids)


func _on_order_event(event: GameEvent) -> void:
	if _selected_set.has(event.subject) and event.name in ORDER_EVENTS:
		request_refresh()
