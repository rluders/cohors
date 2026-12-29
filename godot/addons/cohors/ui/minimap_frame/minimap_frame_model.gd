class_name MinimapFrameModel
extends RefCounted
## What a MinimapFrame does (#416), without rendering: the orders a right click on the minimap issues, and
## the attack alerts (pings) it shows.
##
## Orders: order_at(world_position) issues "the current order" at a map point through the context's
## CommandManager. While the manager is targeting (#408), that is the targeted order with its payload
## (CommandManager.issue_targeted_hit); otherwise the order a right click in the world would give
## (CommandManager.input_order_type: a MOVE, or an ATTACK_MOVE while the attack-move key is held) to that
## point. Either way the queue policy is the held modifiers' (CommandManager.input_policy: Shift appends).
## The point is a ground point (no collider), so it is a point order: a MOVE never turns into an ATTACK or a
## FOLLOW from the minimap.
##
## Alerts: on the context's `combat_channel` (E-04), a DAMAGE_APPLIED or DAMAGE_ABSORBED on an entity of the
## local team (HudContext.team_of, else the entity's `team` property) makes a ping at the entity's place on the
## map plane and emits `alerted`, a hook for a sound. Throttled: a hit within `alert_radius` (world units) of
## an alert younger than `alert_interval` seconds makes none, so a fight makes one ping per interval and
## place, and an attack somewhere else still alerts. A ping shows for `ping_duration` seconds; at most
## `max_pings` show (the oldest goes first). A ping keeps only a position, never the entity, so a unit that
## dies or leaves takes nothing with it: its ping still marks where the attack was until it expires.
## Time comes from `clock` (milliseconds; Time.get_ticks_msec by default), so tests set it.

## The pings changed: one was added, or expire() removed some.
signal pings_changed
## An attack alert passed the throttle at `world_position` (map plane), on entity `entity_id`.
signal alerted(world_position: Vector2, entity_id: int)

const ALERT_EVENTS: Array[StringName] = [GameEvents.DAMAGE_APPLIED, GameEvents.DAMAGE_ABSORBED]

var context: HudContext
var alerts_enabled := true
## Seconds an alert keeps hits near it from alerting again.
var alert_interval := 8.0
## World units around an alert where hits are throttled.
var alert_radius := 10.0
## Seconds a ping shows.
var ping_duration := 3.0
var max_pings := 8
## `func() -> int`: the time in milliseconds.
var clock: Callable = Time.get_ticks_msec
## Where entities are resolved for their place and team; the widget sets it (EntityRegistry.find_for).
var registry: EntityRegistry

var _widget := "MinimapFrame"
var _combat: EventChannel
var _ping_positions := PackedVector2Array()
var _ping_times := PackedInt64Array()
var _alert_positions := PackedVector2Array()
var _alert_times := PackedInt64Array()


## Binds to `hud` (null unbinds). Returns false, with HudContext.require's warning, when the context has no
## `commands` (right clicks then issue nothing) or, with `alerts_enabled`, no `combat_channel` (no pings).
func bind(hud: HudContext, widget := "MinimapFrame") -> bool:
	release()
	context = hud
	_widget = widget
	if hud == null:
		return false
	var needs: Array[StringName] = [&"commands"]
	if alerts_enabled:
		needs.append(&"combat_channel")
	var ok := hud.require(widget, needs)
	if alerts_enabled and hud.combat_channel != null:
		_combat = hud.combat_channel
		_combat.subscribe(_on_combat_event)
	return ok


## Stops listening and clears the pings and the throttle.
func release() -> void:
	if _combat != null:
		_combat.unsubscribe(_on_combat_event)
	_combat = null
	context = null
	var had_pings := not _ping_positions.is_empty()
	_ping_positions.clear()
	_ping_times.clear()
	_alert_positions.clear()
	_alert_times.clear()
	if had_pings:
		pings_changed.emit()


## Issues the current order at `world_position` (Vector3 on the ground in 3D, Vector2 in 2D), as the class
## notes say. Returns the commands that entered the queue; empty without a CommandManager.
func order_at(world_position: Variant) -> Array[Command]:
	if context == null or not context.require(_widget, [&"commands"] as Array[StringName]):
		return [] as Array[Command]
	var commands := context.commands
	var hit := {"position": world_position}
	var policy := commands.input_policy()
	if commands.is_targeting():
		return commands.issue_targeted_hit(hit, policy)
	return commands.issue_hit(hit, policy, commands.input_order_type())


## Raises an attack alert on `entity_id` at `world_position` (map plane) unless the throttle holds it. True
## when it made a ping.
func alert(entity_id: int, world_position: Vector2) -> bool:
	if not world_position.is_finite():
		return false
	var now := _now()
	var interval := int(alert_interval * 1000.0)
	# Forget alerts past their interval, oldest first (they are in time order).
	var expired := 0
	while expired < _alert_times.size() and now - _alert_times[expired] >= interval:
		expired += 1
	if expired > 0:
		_alert_positions = _alert_positions.slice(expired)
		_alert_times = _alert_times.slice(expired)
	for position in _alert_positions:
		if position.distance_to(world_position) <= alert_radius:
			return false
	_alert_positions.append(world_position)
	_alert_times.append(now)
	_ping_positions.append(world_position)
	_ping_times.append(now)
	while _ping_positions.size() > maxi(max_pings, 1):
		_ping_positions.remove_at(0)
		_ping_times.remove_at(0)
	alerted.emit(world_position, entity_id)
	pings_changed.emit()
	return true


## Removes the pings older than `ping_duration`; emits `pings_changed` when any went.
func expire() -> void:
	var now := _now()
	var duration := int(ping_duration * 1000.0)
	var gone := 0
	while gone < _ping_times.size() and now - _ping_times[gone] >= duration:
		gone += 1
	if gone == 0:
		return
	_ping_positions = _ping_positions.slice(gone)
	_ping_times = _ping_times.slice(gone)
	pings_changed.emit()


## Milliseconds until the oldest ping expires (0 when it already has), or -1 without pings.
func next_expiry() -> int:
	if _ping_times.is_empty():
		return -1
	return maxi(0, _ping_times[0] + int(ping_duration * 1000.0) - _now())


func ping_count() -> int:
	return _ping_positions.size()


## The map-plane positions of the shown pings, oldest first.
func get_pings() -> PackedVector2Array:
	return _ping_positions


func _on_combat_event(event: GameEvent) -> void:
	if not ALERT_EVENTS.has(event.name) or not alerts_enabled or context == null:
		return
	var node := _resolve(event.subject)
	if not _is_local(event.subject, node):
		return
	alert(event.subject, _plane_position(node))


func _is_local(id: int, node: Node) -> bool:
	if context.team_of.is_valid():
		return int(context.team_of.call(id)) == context.local_team
	if node == null:
		return false
	var team: Variant = node.get("team")
	return team != null and int(team) == context.local_team


func _resolve(id: int) -> Node:
	if registry == null or not is_instance_valid(registry):
		return null
	return registry.resolve(id) as Node


func _plane_position(node: Node) -> Vector2:
	if node is Node3D:
		var p := (node as Node3D).global_position
		return Vector2(p.x, p.z)
	if node is Node2D:
		return (node as Node2D).global_position
	return Vector2.INF


func _now() -> int:
	return int(clock.call())
