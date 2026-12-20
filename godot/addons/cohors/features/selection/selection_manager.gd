extends BaseManager
class_name SelectionManager
## Selection by EntityId (M1-08; C-01, C-02, C-03, C-04, E-02). The selection is an insertion-ordered
## set of IDs: order matters for command targeting. Entities are found through the world's
## EntityRegistry and the picking seam, filtered by their own `team`, and must have a
## SelectableComponent. Each actual change emits ENTITY_DESELECTED / ENTITY_SELECTED per entity, then
## one SELECTION_CHANGED, on `selection_events` (optional) and via the `selection_changed` signal.
##
## Simulated units (M4-06, C-12): with a `simulation` set, a click or a box also picks the units the
## world's spatial index reports (query_circle / query_rect) and never walks Nodes. The screen box is
## projected onto the ground plane, the index returns the candidates in that area, and each candidate's
## position is projected back to the screen to decide whether it is inside the box. Simulated units have
## no Node, so they carry no SelectableComponent; they belong to this manager's team, and the visuals
## are the presentation adapters' job (they react to `selection_changed`). Node entities (special units,
## buildings) keep the registry path and stay selectable alongside them.

## Emitted once per actual change with the new selection, in insertion order.
signal selection_changed(ids: Array[int])

const CLICK_DISTANCE_THRESHOLD : float = 16.0

@export var selection_box: ColorRect
## Collision masks for picking (M0-10).
@export var picking_profile: PickingProfile = PickingProfile.new()
## Channel for E-02 selection events; optional.
@export var selection_events: EventChannel
## Channel for E-11 ownership events; optional (M9-03). An entity that leaves this manager's team is dropped
## from the selection.
@export var ownership_events: EventChannel
## The simulation whose units can be selected by ID; optional (M4-06).
@export var simulation: SimulationFacade
## Where simulated units are drawn (M4-04): when set, the 3D box test projects each unit's presentation
## position, height included, instead of its ground-plane position. Optional.
var presentation: PresentationSnapshot
## Tallest height above `ground_height` a presentation position can have; the box query also covers the
## ground area the box sees at that height. Only used with `presentation` in 3D.
@export_range(0.0, 100.0, 0.1, "or_greater") var max_presentation_height: float = 0.0
## Pick radius around the ground point under a click, in simulation units, for simulated units.
@export_range(0.05, 50.0, 0.05, "or_greater") var click_radius: float = 1.0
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


func _ready() -> void:
	if ownership_events != null and not Engine.is_editor_hint():
		ownership_events.subscribe(_on_ownership_event)


func _exit_tree() -> void:
	if ownership_events != null:
		ownership_events.unsubscribe(_on_ownership_event)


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
	var seen := {}
	var view := _view()
	view.prefetch(ids)
	for id in ids:
		if not seen.has(id) and (_selectable(id) != null or view.is_simulated(id)):
			seen[id] = true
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
		var selectable := _selectable(id) as SelectableComponent
		if selectable != null:
			selectable.select()
		_emit(GameEvents.ENTITY_SELECTED, id)
	_emit_changed()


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
	var picking: RefCounted = Picking.for_viewport(get_viewport())
	var result: Dictionary = picking.pick(screen_position, picking_profile.select_mask)
	if registry != null and not result.is_empty() and result.get("collider") != null:
		# The collider may be the entity or one of its children.
		var node: Node = result["collider"]
		while node != null:
			var id := registry.id_of(node)
			if id != EntityId.INVALID:
				return [id]
			node = node.get_parent()
	return _sim_ids_at(picking, screen_position)


func _ids_in_rect(rect: Rect2) -> Array[int]:
	var ids: Array[int] = []
	var registry := _get_registry()
	if registry == null:
		return _sim_ids_in_rect(Picking.for_viewport(get_viewport()), rect)
	var picking: RefCounted = Picking.for_viewport(get_viewport())
	ids.append_array(_sim_ids_in_rect(picking, rect))
	for id in registry.live_ids():
		var entity := registry.resolve(id) as Node
		if _selectable(id) == null:
			continue
		var screen_position: Vector2 = picking.world_to_screen(entity.get("global_position"))
		if rect.has_point(screen_position):
			ids.append(id)
	return ids


## The simulated unit under the cursor (the nearest to the ground point), as an array of 0 or 1 IDs.
func _sim_ids_at(picking: RefCounted, screen_position: Vector2) -> Array[int]:
	var ids: Array[int] = []
	if simulation == null:
		return ids
	var ground: Variant = picking.screen_to_world(screen_position)
	if ground == null:
		return ids
	ids.assign(simulation.query_circle(_to_plane(ground), click_radius, 1))
	return ids


## Simulated units whose projected screen position is inside `rect`, found through the spatial index.
func _sim_ids_in_rect(picking: RefCounted, rect: Rect2) -> Array[int]:
	var ids: Array[int] = []
	if simulation == null:
		return ids
	# The box on the ground: the bounds of its four corners (corners that miss the ground are skipped).
	# With presentation heights, the same corners at the tallest height widen the candidate area.
	var is_3d: bool = picking.get_dimension() == SpatialDimension.DIM_3D
	var ground_height: float = picking.get("ground_height") if picking.get("ground_height") != null else 0.0
	var heights: Array[float] = [ground_height]
	if is_3d and presentation != null and max_presentation_height > 0.0:
		heights.append(ground_height + max_presentation_height)
	var bounds := Rect2()
	var have_bounds := false
	for height in heights:
		if is_3d:
			picking.set("ground_height", height)
		for corner in [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]:
			var ground: Variant = picking.screen_to_world(corner)
			if ground == null:
				continue
			var point := _to_plane(ground)
			bounds = Rect2(point, Vector2.ZERO) if not have_bounds else bounds.expand(point)
			have_bounds = true
	if is_3d:
		picking.set("ground_height", ground_height)
	if not have_bounds:
		return ids
	var candidates := simulation.query_rect(bounds)
	if simulation.was_last_query_truncated():
		push_warning("SelectionManager: the box holds more simulated units than the query cap; selecting the nearest to its centre")
	# One boundary call for every candidate position.
	var planes := simulation.get_positions(candidates)
	for i in candidates.size():
		var id := candidates[i]
		var plane := planes[i]
		var world: Variant = plane
		if is_3d:
			world = Vector3(plane.x, ground_height, plane.y)
			if presentation != null and presentation.has_entity(id):
				world = presentation.position_of(id)
		if rect.has_point(picking.world_to_screen(world)):
			ids.append(id)
	return ids


## A ground-plane point (Vector2 in 2D, Vector3 in 3D) on the simulation plane: (x, y) or (x, z).
func _to_plane(world: Variant) -> Vector2:
	return Vector2(world.x, world.z) if world is Vector3 else world


func _view() -> EntityRegistryView:
	return EntityRegistryView.new(_get_registry(), simulation)


## The SelectableComponent of a live entity of this team, or null.
func _selectable(id: int) -> Node:
	var registry := _get_registry()
	if registry == null:
		return null
	var entity := registry.resolve(id) as Node
	if entity == null or not "team" in entity or entity.get("team") != team:
		return null
	return BaseComponent.find_on(entity, SelectableComponent)


func _watch(id: int) -> Callable:
	if _get_registry() == null or _get_registry().resolve(id) == null:
		return Callable()  # a simulated unit has no Node to watch
	var watcher := _on_selected_entity_exiting.bind(id)
	var entity := _get_registry().resolve(id) as Node
	entity.tree_exiting.connect(watcher, CONNECT_ONE_SHOT)
	return watcher


## Removes `id` from the selection: visuals, watcher, and ENTITY_DESELECTED.
func _drop(id: int) -> void:
	var watcher: Callable = _selected.get(id, Callable())
	_selected.erase(id)
	var registry := _get_registry()
	var entity: Node = registry.resolve(id) as Node if registry != null else null
	if entity != null:
		if entity.tree_exiting.is_connected(watcher):
			entity.tree_exiting.disconnect(watcher)
		var selectable := BaseComponent.find_on(entity, SelectableComponent) as SelectableComponent
		if selectable != null:
			selectable.deselect()
	_emit(GameEvents.ENTITY_DESELECTED, id)


## OWNERSHIP_CHANGED: a selected entity that no longer belongs to this team leaves the selection.
func _on_ownership_event(event: GameEvent) -> void:
	if event.name != GameEvents.OWNERSHIP_CHANGED or not _selected.has(event.subject):
		return
	if _selectable(event.subject) == null:
		var next := get_selected_ids()
		next.erase(event.subject)
		select_ids(next)


## A selected entity left the tree (despawn): its ID is now stale, so drop it.
func _on_selected_entity_exiting(id: int) -> void:
	if not _selected.has(id):
		return
	_selected.erase(id)
	_emit(GameEvents.ENTITY_DESELECTED, id)
	_emit_changed()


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
