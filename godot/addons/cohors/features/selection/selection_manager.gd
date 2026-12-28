@tool
@icon("res://addons/cohors/icons/selection_manager.svg")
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
##
## Containment (M9-02): with a `containment` set, an entity inside a container (a garrison or transport) is not
## spatial, so it cannot be selected, and a selected entity that enters a container leaves the selection.
##
## Control groups (#310): `control_groups` keeps ten saved selections. The InputMap actions
## `control_group_save_0`..`9` (Ctrl+digit in this project) save the selection, `control_group_0`..`9`
## (the digit) recall it, and a second recall of the same digit within `double_press_window` seconds
## also centres `camera` on the group. Groups hold this team's selectable Node entities (units and
## buildings) and simulated units; they are pruned on use, so despawned or converted members drop out.
## For a HUD (#407), `get_control_group(digit)` and `get_control_group_count(digit)` read a group's live
## members, and `control_groups_changed(digit)` fires once per change: on save or clear, as soon as a Node
## member leaves the tree (it died, despawned, or was removed or reparented), on `ownership_events` leaves this
## team, or on `combat_events` is destroyed while its Node stays in the tree (#414), and when a read prunes a
## member that left another way (a simulated unit). A Node member whose DamageableComponent is no longer alive
## is never a live member, with or without `combat_events`.

## Emitted once per actual change with the new selection, in insertion order.
signal selection_changed(ids: Array[int])
## Emitted once each time control group `digit` changes: saved, cleared, or a member removed.
signal control_groups_changed(digit: int)

const CLICK_DISTANCE_THRESHOLD : float = 16.0
## InputMap action names, formatted with the digit 0–9. Undefined actions are ignored.
const CONTROL_GROUP_ACTION := "control_group_%d"
const CONTROL_GROUP_SAVE_ACTION := "control_group_save_%d"
# Loaded by path, never named: DamageableComponent names C# bridge types, and the editor's project setup names this
# script, so a clean install compiles it before the C# assembly is built (#370, #371).
const DAMAGEABLE_COMPONENT_PATH := "res://addons/cohors/features/combat/damageable_component.gd"

@export var selection_box: ColorRect
## Collision masks for picking (M0-10).
@export var picking_profile: PickingProfile = PickingProfile.new()
## Channel for E-02 selection events; optional.
@export var selection_events: EventChannel
## Channel for E-11 ownership events; optional (M9-03). An entity that leaves this manager's team is dropped
## from the selection.
@export var ownership_events: EventChannel
## Channel for E-04 combat events; optional (#414). An ENTITY_DESTROYED takes the entity out of its control
## groups at once (a dead building or unit can stay in the tree for its death animation).
@export var combat_events: EventChannel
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
## A ContainmentBridge, optional (M9-02): contained entities are not selectable.
var containment: RefCounted:
	set(value):
		if containment != null and containment.is_connected("occupant_entered", _on_occupant_entered):
			containment.disconnect("occupant_entered", _on_occupant_entered)
		containment = value
		if containment != null:
			containment.connect("occupant_entered", _on_occupant_entered)
## The camera a double recall centres on the group: a `CameraController` or `CameraController2D` (any
## node with `center_on(point)`). Optional.
@export var camera: Node
## Seconds within which a second recall of the same group also centres the camera; 0 turns it off.
@export_range(0.0, 2.0, 0.05) var double_press_window: float = 0.3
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
## The saved control groups; membership is checked against this manager's team.
var control_groups: ControlGroups
## id -> the callable watching a control group member's tree exit (Node members only).
var _group_watchers := {}
## The last recalled digit and when (Time.get_ticks_msec), for the double press.
var _last_recall_digit := -1
var _last_recall_msec := 0


func _init() -> void:
	control_groups = ControlGroups.new(_group_members)
	control_groups.group_changed.connect(_on_control_group_changed)


func _ready() -> void:
	if NodeWarnings.idle_in_editor(self):
		return
	if ownership_events != null:
		ownership_events.subscribe(_on_ownership_event)
	if combat_events != null:
		combat_events.subscribe(_on_combat_event)


## The scene tree warnings (#398): the selection channel the rest of the scene listens on.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	NodeWarnings.add(warnings, NodeWarnings.missing_channel(selection_events, "selection_events", &"selection", "selection changes are not published, so the CommandManager orders nobody"))
	NodeWarnings.add(warnings, NodeWarnings.channel_domain_problem(selection_events, "selection_events", &"selection"))
	NodeWarnings.add(warnings, NodeWarnings.channel_domain_problem(ownership_events, "ownership_events", &"ownership"))
	NodeWarnings.add(warnings, NodeWarnings.channel_domain_problem(combat_events, "combat_events", &"combat"))
	return warnings


## Quick fix (#398): assign the selection channel another node of the scene uses.
func get_configuration_fixes() -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	NodeWarnings.add_fix(fixes, NodeWarnings.assign_channel_fix(self, &"selection_events", &"selection"))
	return fixes


func _enter_tree() -> void:
	_sync_group_watchers()


func _exit_tree() -> void:
	if ownership_events != null:
		ownership_events.unsubscribe(_on_ownership_event)
	if combat_events != null:
		combat_events.unsubscribe(_on_combat_event)
	for id in _group_watchers.keys():
		_unwatch_group_member(id)


## While a drag is on, the pointer motion and the `select` release are read here, before the interface
## sees them: the box follows the pointer over controls, and the release ends the drag wherever it
## happens, over a control or outside the window.
func _input(event: InputEvent) -> void:
	if not is_dragging:
		return
	if event is InputEventMouseMotion:
		_update_selection_box(event.position)
	elif event.is_action_released("select"):
		_end_selection(_event_position(event))


## A `select` press starts a click or a box only when it reaches the world: a press a control handled
## (a HUD button) never gets here, so it leaves the selection alone.
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("select"):
		_start_selection(_event_position(event))
		return
	if not event is InputEventKey or not event.is_pressed() or event.is_echo():
		return
	for digit in ControlGroups.DIGIT_COUNT:
		if _is_action(event, CONTROL_GROUP_SAVE_ACTION % digit):
			save_control_group(digit)
		elif _is_action(event, CONTROL_GROUP_ACTION % digit):
			recall_control_group(digit)
		else:
			continue
		get_viewport().set_input_as_handled()
		return


## Saves the current selection as control group `digit`; an empty selection clears it. Returns false
## when nothing was saved (an invalid digit, or a selection with none of this team's entities).
func save_control_group(digit: int) -> bool:
	return control_groups.save(digit, get_selected_ids())


## Control group `digit`'s live members, in saved order (a copy; empty for an empty or invalid digit).
## The same members a recall selects: this team's selectable Node entities and live simulated units.
## Contained members stay in the group, although a recall does not select them while they are inside.
func get_control_group(digit: int) -> Array[int]:
	return control_groups.members(digit)


## The number of control group `digit`'s live members.
func get_control_group_count(digit: int) -> int:
	return control_groups.count(digit)


## Selects control group `digit`'s live members. A second recall of the same digit within
## `double_press_window` also centres `camera` on the group. Returns false, leaving the selection
## unchanged, when the group is empty.
func recall_control_group(digit: int) -> bool:
	var ids := control_groups.recall(digit)
	if ids.is_empty():
		_last_recall_digit = -1
		return false
	select_ids(ids)
	var now := Time.get_ticks_msec()
	if digit == _last_recall_digit and now - _last_recall_msec < int(double_press_window * 1000.0):
		center_on_control_group(digit)
		_last_recall_digit = -1
	else:
		_last_recall_digit = digit
		_last_recall_msec = now
	return true


## Centres `camera` on the centroid of control group `digit`. Returns false without a camera or a group.
func center_on_control_group(digit: int) -> bool:
	var centroid: Variant = control_group_centroid(digit)
	if camera == null or centroid == null or not camera.has_method("center_on"):
		return false
	camera.call("center_on", centroid)
	return true


## The mean world position of control group `digit`'s live members: a Vector3 in 3D, a Vector2 in 2D;
## null for an empty group. Simulated units count at their presentation position when there is one,
## otherwise on the ground plane.
func control_group_centroid(digit: int) -> Variant:
	var ids := control_groups.members(digit)
	if ids.is_empty():
		return null
	var view := _view()
	var planes := view.simulated_positions(ids)
	var is_3d: bool = Picking.for_viewport(get_viewport()).get_dimension() == SpatialDimension.DIM_3D
	var sum: Variant = Vector3.ZERO if is_3d else Vector2.ZERO
	var count := 0
	for id in ids:
		var point: Variant = null
		var entity := view.resolve(id) as Node
		if entity != null and entity.get("global_position") != null:
			point = entity.get("global_position")
		elif planes.has(id):
			var plane: Vector2 = planes[id]
			point = Vector3(plane.x, 0.0, plane.y) if is_3d else plane
			if is_3d and presentation != null and presentation.has_entity(id):
				point = presentation.position_of(id)
		if point == null or (point is Vector3) != is_3d:
			continue
		sum += point
		count += 1
	return sum / count if count > 0 else null


func _is_action(event: InputEvent, action: StringName) -> bool:
	return InputMap.has_action(action) and event.is_action_pressed(action, false, true)


## ControlGroups member filter: this team's selectable Node entities that are not dead, and live simulated units.
func _group_members(ids: Array[int]) -> Array[int]:
	var view := _view()
	view.prefetch(ids)
	var kept: Array[int] = []
	for id in ids:
		var selectable := _selectable(id)
		if (selectable != null and not _is_dead(id)) or (selectable == null and view.is_simulated(id)):
			kept.append(id)
	return kept


## True when `id`'s Node has a DamageableComponent that is no longer alive (destroyed, still in the tree).
func _is_dead(id: int) -> bool:
	var registry := _get_registry()
	var entity: Node = registry.resolve(id) as Node if registry != null else null
	var damageable: Node = BaseComponent.find_on(entity, load(DAMAGEABLE_COMPONENT_PATH))
	return damageable != null and not damageable.call(&"is_alive")


## ENTITY_DESTROYED (#414): a destroyed entity leaves its control groups now, even while its Node stays in the
## tree; control_groups_changed fires for each group that held it.
func _on_combat_event(event: GameEvent) -> void:
	if event.name == GameEvents.ENTITY_DESTROYED:
		control_groups.remove(event.subject)


## group_changed: watches the tree exit of every Node member, then relays the change.
func _on_control_group_changed(digit: int) -> void:
	_sync_group_watchers()
	control_groups_changed.emit(digit)


## Connects a watcher to each Node member of any group and drops the watchers of IDs no group holds.
## Outside the tree no member is watched; `_enter_tree` connects them again.
func _sync_group_watchers() -> void:
	if not is_inside_tree():
		return
	var held := {}
	for digit in ControlGroups.DIGIT_COUNT:
		for id in control_groups.stored(digit):
			held[id] = true
	for id in _group_watchers.keys():
		if not held.has(id):
			_unwatch_group_member(id)
	var registry := _get_registry()
	if registry == null:
		return
	for id in held:
		if _group_watchers.has(id):
			continue
		var entity := registry.resolve(id) as Node
		if entity == null:
			continue
		var watcher := _on_group_member_exiting.bind(id)
		entity.tree_exiting.connect(watcher, CONNECT_ONE_SHOT)
		_group_watchers[id] = watcher


func _unwatch_group_member(id: int) -> void:
	var watcher: Callable = _group_watchers[id]
	_group_watchers.erase(id)
	var registry := _get_registry()
	var entity: Node = registry.resolve(id) as Node if registry != null else null
	if entity != null and entity.tree_exiting.is_connected(watcher):
		entity.tree_exiting.disconnect(watcher)


## A group member left the tree (died or despawned): its ID is stale, so it leaves its groups now.
func _on_group_member_exiting(id: int) -> void:
	_group_watchers.erase(id)
	control_groups.remove(id)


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
## another team, not selectable, or inside a container. Emits events only when the selection actually
## changes.
func select_ids(ids: Array[int]) -> void:
	var next: Array[int] = []
	var seen := {}
	var view := _view()
	view.prefetch(ids)
	for id in ids:
		if not seen.has(id) and _is_spatial(id) and (_selectable(id) != null or view.is_simulated(id)):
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


func _event_position(event: InputEvent) -> Vector2:
	return event.position if event is InputEventMouse else get_viewport().get_mouse_position()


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


## OWNERSHIP_CHANGED: an entity that no longer belongs to this team leaves its control groups and the
## selection.
func _on_ownership_event(event: GameEvent) -> void:
	if event.name != GameEvents.OWNERSHIP_CHANGED:
		return
	if _group_watchers.has(event.subject) and _selectable(event.subject) == null:
		control_groups.remove(event.subject)
	if not _selected.has(event.subject):
		return
	if _selectable(event.subject) == null:
		var next := get_selected_ids()
		next.erase(event.subject)
		select_ids(next)


## False while `id` is inside a container of `containment`.
func _is_spatial(id: int) -> bool:
	return containment == null or containment.is_spatial(id)


## occupant_entered: a selected entity that went into a container leaves the selection.
func _on_occupant_entered(_container: int, occupant: int) -> void:
	if _selected.has(occupant):
		var next := get_selected_ids()
		next.erase(occupant)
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
