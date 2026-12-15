extends BaseManager
class_name SelectionManager
## Selection by EntityId (M1-08; C-01, C-02, C-03, C-04, E-02). The selection is an insertion-ordered
## set of IDs: order matters for command targeting. Entities are found through the world's
## EntityRegistry and the picking seam, filtered by their own `team`, and must have a
## SelectableComponent. Each actual change emits ENTITY_DESELECTED / ENTITY_SELECTED per entity, then
## one SELECTION_CHANGED, on `selection_events` (optional) and via the `selection_changed` signal.

## Emitted once per actual change with the new selection, in insertion order.
signal selection_changed(ids: Array[int])

const CLICK_DISTANCE_THRESHOLD : float = 16.0

@export var selection_box: ColorRect
## Collision masks for picking (M0-10).
@export var picking_profile: PickingProfile = PickingProfile.new()
## Channel for E-02 selection events; optional.
@export var selection_events: EventChannel
@export var team: int = 0:
	set(value):
		if value < 0:
			push_error("Team ID cannot be negative")
			return
		team = value

var is_dragging: bool = false
var start_sel_pos: Vector2 = Vector2.ZERO
var end_sel_pos: Vector2 = Vector2.ZERO

## id -> the callable watching that entity's tree exit. Dictionaries keep insertion order.
var _selected := {}
var _registry: EntityRegistry


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("select"):
		_start_selection(_get_mouse_position())
	elif Input.is_action_just_released("select"):
		_end_selection(_get_mouse_position())
	if is_dragging:
		_update_selection_box(_get_mouse_position())


## The selected IDs in insertion order.
func get_selected_ids() -> Array[int]:
	var ids: Array[int] = []
	ids.assign(_selected.keys())
	return ids


func is_selected(id: int) -> bool:
	return _selected.has(id)


## Replaces the selection with the click result at `screen_position` (empty when nothing selectable).
func select_at(screen_position: Vector2) -> void:
	select_ids(_ids_at(screen_position))


## Replaces the selection with this team's selectable entities whose screen position is inside `rect`.
func select_in_rect(rect: Rect2) -> void:
	select_ids(_ids_in_rect(rect))


func clear_selection() -> void:
	select_ids([])


## Replaces the selection with `ids` (kept in the given order), dropping any that are stale, of
## another team, or not selectable. Emits events only when the selection actually changes.
func select_ids(ids: Array[int]) -> void:
	var next: Array[int] = []
	for id in ids:
		if not next.has(id) and _selectable(id) != null:
			next.append(id)
	var previous := get_selected_ids()
	if next == previous:
		return
	for id in previous:
		if not next.has(id):
			_drop(id)
	var added: Array[int] = []
	for id in next:
		if not _selected.has(id):
			added.append(id)
	# Rebuild in the requested order; existing watchers are kept.
	var watchers := _selected
	_selected = {}
	for id in next:
		_selected[id] = watchers[id] if watchers.has(id) else _watch(id)
	for id in added:
		var entity := _get_registry().resolve(id) as BaseEntity
		_set_legacy_group(entity, true)
		(entity.get_component(SelectableComponent) as SelectableComponent).select()
		_emit(GameEvents.ENTITY_SELECTED, id)
	_emit_changed()


func get_team_group_name() -> String:
	return "team_%d_selected" % team


func _start_selection(start_pos: Vector2) -> void:
	is_dragging = true
	start_sel_pos = start_pos
	if selection_box:
		selection_box.visible = true
		selection_box.position = start_pos
		selection_box.size = Vector2.ZERO


func _end_selection(end_pos: Vector2) -> void:
	is_dragging = false
	if selection_box:
		selection_box.visible = false
	end_sel_pos = end_pos
	if start_sel_pos.distance_squared_to(end_pos) < CLICK_DISTANCE_THRESHOLD:
		select_at(end_pos)
	else:
		select_in_rect(Rect2(start_sel_pos, end_sel_pos - start_sel_pos).abs())


func _update_selection_box(current_pos: Vector2) -> void:
	end_sel_pos = current_pos
	if selection_box:
		var rect = Rect2(start_sel_pos, end_sel_pos - start_sel_pos).abs()
		selection_box.position = rect.position
		selection_box.size = rect.size


func _get_mouse_position() -> Vector2:
	return get_viewport().get_mouse_position()


func _ids_at(screen_position: Vector2) -> Array[int]:
	var registry := _get_registry()
	var result: Dictionary = Picking.for_viewport(get_viewport()).pick(screen_position, picking_profile.select_mask)
	if registry == null or result.is_empty() or result.get("collider") == null:
		return []
	# The collider may be the entity or one of its children.
	var node: Node = result["collider"]
	while node != null:
		var id := registry.id_of(node)
		if id != EntityId.INVALID:
			return [id]
		node = node.get_parent()
	return []


func _ids_in_rect(rect: Rect2) -> Array[int]:
	var ids: Array[int] = []
	var registry := _get_registry()
	if registry == null:
		return ids
	var picking: RefCounted = Picking.for_viewport(get_viewport())
	for id in registry.live_ids():
		var entity := registry.resolve(id) as BaseEntity
		if entity == null or entity.team != team or not entity.has_component(SelectableComponent):
			continue
		var screen_position: Vector2 = picking.world_to_screen(entity.global_position)
		if rect.has_point(screen_position):
			ids.append(id)
	return ids


## The SelectableComponent of a live entity of this team, or null.
func _selectable(id: int) -> Node:
	var registry := _get_registry()
	if registry == null:
		return null
	var entity := registry.resolve(id) as BaseEntity
	if entity == null or entity.team != team:
		return null
	return entity.get_component(SelectableComponent)


func _watch(id: int) -> Callable:
	var watcher := _on_selected_entity_exiting.bind(id)
	var entity := _get_registry().resolve(id) as Node
	entity.tree_exiting.connect(watcher, CONNECT_ONE_SHOT)
	return watcher


## Removes `id` from the selection: visuals, legacy group, watcher, and ENTITY_DESELECTED.
func _drop(id: int) -> void:
	var watcher: Callable = _selected.get(id, Callable())
	_selected.erase(id)
	var registry := _get_registry()
	var entity: BaseEntity = registry.resolve(id) as BaseEntity if registry != null else null
	if entity != null:
		if entity.tree_exiting.is_connected(watcher):
			entity.tree_exiting.disconnect(watcher)
		_set_legacy_group(entity, false)
		var selectable := entity.get_component(SelectableComponent) as SelectableComponent
		if selectable != null:
			selectable.deselect()
	_emit(GameEvents.ENTITY_DESELECTED, id)


## A selected entity left the tree (despawn): its ID is now stale, so drop it.
func _on_selected_entity_exiting(id: int) -> void:
	if not _selected.has(id):
		return
	_selected.erase(id)
	_emit(GameEvents.ENTITY_DESELECTED, id)
	_emit_changed()


# Transitional (M1-08 → M1-09): the prototype CommandManager still reads this group.
func _set_legacy_group(entity: Node, member: bool) -> void:
	if entity == null:
		return
	if member:
		entity.add_to_group(get_team_group_name())
	else:
		entity.remove_from_group(get_team_group_name())


func _emit(event_name: StringName, id: int) -> void:
	if selection_events != null:
		selection_events.emit(GameEvent.create(event_name, id))


func _emit_changed() -> void:
	var ids := get_selected_ids()
	selection_changed.emit(ids)
	if selection_events != null:
		selection_events.emit(GameEvent.create(GameEvents.SELECTION_CHANGED, EntityId.INVALID, EntityId.INVALID, null, {"selected": ids}))


func _get_registry() -> EntityRegistry:
	if _registry == null or not is_instance_valid(_registry):
		_registry = EntityRegistry.find_for(self)
	return _registry
