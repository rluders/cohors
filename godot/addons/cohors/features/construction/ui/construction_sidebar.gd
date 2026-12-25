@icon("res://addons/cohors/icons/construction_sidebar.svg")
extends PanelContainer
class_name ConstructionSidebar
## Command & Conquer style build sidebar (#14): build first, place when ready.
##
## Flow: click a building -> it joins the queue -> progress -> "READY" -> click it again -> a ghost follows
## the cursor, previewed through the ConstructionBridge (valid / invalid) -> left click places, right click or
## Escape returns it to "ready" (nothing is lost). Right click on a building button cancels its last queued
## item (or drops a ready one).
##
## Who owns what:
## - The queue and its progress are a C# ProductionModel (C-18): order, capacity, carry-over between items.
##   Build time is `RequiredWork / work_per_second`. While a building is ready the queue holds, as in C&C.
## - Validation and the commit are the ConstructionBridge's (M8-04): the ghost's tint is `preview()`, the click is
##   `commit()`. A placed building is already built, so the sidebar adds its whole `RequiredWork` at once
##   (`contribute_batch`, the producer as builder): the bridge fires `site_placed`, `site_started` and
##   `site_completed` synchronously, and the host spawns the building from `site_completed` as it always does.
## - Drawing the ghost and mapping the cursor to the ground are the host's: only the host knows its camera and
##   world scale. Set `screen_to_ground` and listen to `placement_updated`.
##
## Everything the mouse does also exists as a public method (`press`, `cancel_building`, `move_placement`,
## `rotate_placement`, `confirm_placement`, `cancel_placement`) so tests and other input schemes drive the same path.

signal build_queued(definition: BuildingDefinition)
signal build_started(definition: BuildingDefinition)
signal build_progress(definition: BuildingDefinition, progress: float)
signal build_ready(definition: BuildingDefinition)
signal build_cancelled(definition: BuildingDefinition)
signal placement_started(definition: BuildingDefinition)
## `result` is the bridge's preview (or rejected commit): `accepted`, `reason`, `violations`.
signal placement_updated(definition: BuildingDefinition, ground_position: Vector2, ground_rotation: float, result: Dictionary)
## Placement ended without placing; the building is ready again.
signal placement_cancelled(definition: BuildingDefinition)
## `site` is the completed site from `site_completed` (it carries the `reservation` the host now owns).
signal building_placed(definition: BuildingDefinition, site: Dictionary)

const MODEL_SCRIPT := "res://addons/cohors/dotnet/Production/ProductionModel.cs"

## Buildings the sidebar lists, in order. Also settable through configure().
@export var definitions: Array[BuildingDefinition] = []
## Most buildings the queue holds, the one in progress included.
@export var max_queue_size: int = 5
## Work units per second; a building takes `RequiredWork / work_per_second` seconds.
@export var work_per_second: float = 10.0
## First `request_id` the sidebar's commits use; keep it clear of ids your game commits itself.
@export var request_id_base: int = 1000
## Rotate the ghost by `rotate_step` radians (ground plane). KEY_NONE disables it.
@export var rotate_key: Key = KEY_E
@export var rotate_step: float = PI / 2.0
## Advance the queue in _physics_process. Turn it off to drive advance() yourself (tests, a fixed-tick world).
@export var auto_step: bool = true

## `func(screen_position: Vector2, definition: BuildingDefinition) -> Vector2`: the cursor on the ground plane
## (2D: x, y; 3D: x, z), snapped as the host likes. Without it, mouse input moves nothing (call move_placement()).
var screen_to_ground: Callable

var _bridge: ConstructionBridge
var _producer: int = EntityId.INVALID
var _model: RefCounted
var _queued: Dictionary = {} # handle -> BuildingDefinition, mirrors the model
var _ready_items: Array[BuildingDefinition] = []
var _next_handle := 1
var _next_request_id := 0
var _placing: BuildingDefinition
var _position := Vector2.ZERO
var _rotation := 0.0
var _last_result: Dictionary = {}
var _placed_site: Dictionary = {}
var _pending_site := 0
var _rows: Dictionary = {} # BuildingDefinition -> {button, bar}
var _dirty := false # a ProductionModel signal changed what the rows show since the last _refresh()
var _list: VBoxContainer


func _ready() -> void:
	if _list == null:
		_list = VBoxContainer.new()
		add_child(_list)
	_build_rows()


func _exit_tree() -> void:
	_disconnect_bridge()


## Points the sidebar at `bridge` and resets it: an empty queue, nothing ready, no placement. `producer` is the
## packed EntityId of the building that builds (the construction yard): the queue's producer and the builder
## of the placed site. `buildings` replaces `definitions` when non-empty. False when bridge or producer is invalid.
func configure(bridge: ConstructionBridge, producer: int, buildings: Array[BuildingDefinition] = []) -> bool:
	if bridge == null:
		push_error("ConstructionSidebar: configure() needs a ConstructionBridge.")
		return false
	if not EntityId.is_valid(producer):
		push_error("ConstructionSidebar: configure() needs a valid producer EntityId; it builds the placed site.")
		return false
	_disconnect_bridge()
	_bridge = bridge
	_bridge.site_completed.connect(_on_site_completed)
	_producer = producer
	if not buildings.is_empty():
		definitions = buildings
	_model = load(MODEL_SCRIPT).new()
	_model.configure(producer, max_queue_size, 0.0)
	_model.connect(&"queued", _on_queued)
	_model.connect(&"started", _on_started)
	_model.connect(&"progress", _on_progress)
	_model.connect(&"completed", _on_completed)
	_queued.clear()
	_ready_items.clear()
	_next_request_id = request_id_base
	_placing = null
	_last_result = {}
	if is_inside_tree():
		_build_rows()
	return true


func is_configured() -> bool:
	return _bridge != null and _model != null


## What a left click on the building's button does: place it when one is ready, else queue one.
func press(definition: BuildingDefinition) -> bool:
	if _ready_items.has(definition):
		return begin_placement(definition)
	return queue_building(definition)


## Adds `definition` to the queue. False (with a warning) when unconfigured, unlisted or the queue is full.
func queue_building(definition: BuildingDefinition) -> bool:
	if not _check(definition):
		return false
	if work_per_second <= 0.0:
		push_warning("ConstructionSidebar: work_per_second must be positive.")
		return false
	var handle := _next_handle
	_queued[handle] = definition
	if not _model.enqueue(handle, definition.DefinitionKey, definition.RequiredWork / work_per_second, 0):
		_queued.erase(handle)
		return false
	_next_handle += 1
	_refresh()
	return true


## What a right click on the building's button does: cancels its most recently queued item; with none queued,
## drops a ready one (ending its placement). False when there is nothing of that building to cancel.
func cancel_building(definition: BuildingDefinition) -> bool:
	if not is_configured():
		return false
	for index in range(_model.get_count() - 1, -1, -1):
		var handle: int = _model.get_handle(index)
		if _queued.get(handle) == definition:
			_model.cancel(index)
			_queued.erase(handle)
			build_cancelled.emit(definition)
			_refresh()
			return true
	if _ready_items.has(definition):
		if _placing == definition:
			cancel_placement()
		_ready_items.erase(definition)
		build_cancelled.emit(definition)
		_refresh()
		return true
	return false


## Advances the queue by `seconds`; holds while a building is ready (C&C: place it before the next one). Returns
## how many buildings became ready. The rows are redrawn only when the model reported a change (an idle queue
## advances every physics frame and must not rewrite every label). One construction step: runs in _physics_process
## while `auto_step` is on; turn `auto_step` off and call it from your own fixed tick instead.
func advance(seconds: float) -> int:
	if not is_configured() or not _ready_items.is_empty():
		return 0
	var done: int = _model.advance(seconds)
	if _dirty:
		_refresh()
	return done


## The building's state for a UI or a test: `queued` (count, the one in progress included), `building` (true
## when it is the one in progress), `progress` (0..1 of that one), `ready` (count waiting to be placed).
func get_status(definition: BuildingDefinition) -> Dictionary:
	var status := {"queued": 0, "building": false, "progress": 0.0, "ready": _ready_items.count(definition)}
	if not is_configured():
		return status
	for index in _model.get_count():
		if _queued.get(_model.get_handle(index)) == definition:
			status.queued += 1
			if index == 0:
				status.building = true
				status.progress = float(_model.get_progress())
	return status


func is_placing() -> bool:
	return _placing != null


## The building being placed, or null.
func get_placing() -> BuildingDefinition:
	return _placing


## The last preview or rejected commit of the current placement (empty before the first move).
func get_placement_result() -> Dictionary:
	return _last_result


## Starts placing a ready `definition` (another placement in progress is cancelled first). False when none is ready.
func begin_placement(definition: BuildingDefinition) -> bool:
	if not is_configured() or not _ready_items.has(definition):
		return false
	if _placing != null:
		cancel_placement()
	_placing = definition
	_rotation = 0.0
	_last_result = {}
	placement_started.emit(definition)
	_refresh()
	return true


## Moves the ghost to `ground_position` (2D: x, y; 3D: x, z) and previews it. Empty when not placing.
func move_placement(ground_position: Vector2) -> Dictionary:
	if _placing == null:
		return {}
	_position = ground_position
	return _preview()


## Turns the ghost by `radians` on the ground plane and previews it again.
func rotate_placement(radians: float) -> Dictionary:
	if _placing == null:
		return {}
	_rotation = wrapf(_rotation + radians, 0.0, TAU)
	return _preview()


## Commits the ghost where it is. Accepted: the site is completed at once, `building_placed` fires and the
## placement ends. Rejected: nothing changes, `placement_updated` reports why and the placement goes on.
func confirm_placement() -> Dictionary:
	if _placing == null:
		return {}
	var definition := _placing
	var result := _bridge.commit(_request(definition))
	_next_request_id += 1
	if not result.accepted:
		_last_result = result
		placement_updated.emit(definition, _position, _rotation, result)
		return result
	_placed_site = {}
	_pending_site = result.site
	var statuses := _bridge.contribute_batch(PackedInt64Array([result.site]), PackedInt64Array([_producer]),
		PackedInt64Array([definition.RequiredWork]), _bridge.get_tick())
	_pending_site = 0
	if _placed_site.is_empty():
		# Something stopped the site (a listener cancelled it, or the work was refused): keep the building ready.
		push_warning("ConstructionSidebar: site %d did not complete (contribute status %s); the building stays ready." % [
			result.site, statuses])
		if not _bridge.get_site(result.site).is_empty():
			_bridge.cancel(result.site, "sidebar could not complete the site")
		return result
	_ready_items.erase(definition)
	_placing = null
	_last_result = {}
	building_placed.emit(definition, _placed_site)
	_refresh()
	return result


## Ends the placement without placing; the building stays ready.
func cancel_placement() -> void:
	if _placing == null:
		return
	var definition := _placing
	_placing = null
	_last_result = {}
	placement_cancelled.emit(definition)
	_refresh()


func _physics_process(delta: float) -> void:
	if auto_step:
		advance(delta)


func _unhandled_input(event: InputEvent) -> void:
	if _placing == null:
		return
	if event is InputEventMouseMotion:
		_follow_cursor(event.position)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_follow_cursor(event.position)
			confirm_placement()
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			cancel_placement()
			get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			cancel_placement()
			get_viewport().set_input_as_handled()
		elif rotate_key != KEY_NONE and event.keycode == rotate_key:
			rotate_placement(rotate_step)
			get_viewport().set_input_as_handled()


func _follow_cursor(screen_position: Vector2) -> void:
	if screen_to_ground.is_valid():
		move_placement(screen_to_ground.call(screen_position, _placing))


func _check(definition: BuildingDefinition) -> bool:
	if not is_configured():
		push_warning("ConstructionSidebar: call configure() first.")
		return false
	if definition == null or not definitions.has(definition):
		push_warning("ConstructionSidebar: that building is not listed in this sidebar.")
		return false
	return true


func _request(definition: BuildingDefinition) -> Dictionary:
	return {"definition": definition, "request_id": _next_request_id, "position": _position, "rotation": _rotation}


func _preview() -> Dictionary:
	_last_result = _bridge.preview(_request(_placing))
	placement_updated.emit(_placing, _position, _rotation, _last_result)
	return _last_result


func _on_queued(handle: int, _index: int) -> void:
	_dirty = true
	build_queued.emit(_queued.get(handle))


func _on_started(handle: int) -> void:
	_dirty = true
	build_started.emit(_queued.get(handle))


func _on_progress(handle: int, progress: float) -> void:
	_dirty = true
	build_progress.emit(_queued.get(handle), progress)


func _on_completed(handle: int) -> void:
	var definition: BuildingDefinition = _queued.get(handle)
	_queued.erase(handle)
	_ready_items.append(definition)
	_dirty = true
	build_ready.emit(definition)


func _on_site_completed(site: Dictionary) -> void:
	if _pending_site != 0 and site.id == _pending_site:
		_placed_site = site


func _disconnect_bridge() -> void:
	if _bridge != null and _bridge.site_completed.is_connected(_on_site_completed):
		_bridge.site_completed.disconnect(_on_site_completed)


func _build_rows() -> void:
	for child in _list.get_children():
		child.queue_free()
	_rows.clear()
	var title := Label.new()
	title.text = "Build"
	_list.add_child(title)
	for definition in definitions:
		if definition == null:
			continue
		var button := Button.new()
		button.custom_minimum_size = Vector2(160, 0)
		button.pressed.connect(press.bind(definition))
		button.gui_input.connect(_on_button_input.bind(definition))
		var bar := ProgressBar.new()
		bar.max_value = 1.0
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 6)
		_list.add_child(button)
		_list.add_child(bar)
		_rows[definition] = {"button": button, "bar": bar}
	_refresh()


func _on_button_input(event: InputEvent, definition: BuildingDefinition) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		cancel_building(definition)
		accept_event()


## Redraws every row from get_status(). Called on the state changes only: ProductionModel signals (through
## advance()), queue and cancel, placement start and end.
func _refresh() -> void:
	_dirty = false
	for definition: BuildingDefinition in _rows:
		var row: Dictionary = _rows[definition]
		var status := get_status(definition)
		var text := definition.DefinitionKey.capitalize()
		if _placing == definition:
			text += "  PLACING"
		elif status.ready > 0:
			text += "  READY"
		elif status.building:
			text += "  %d%%" % int(status.progress * 100.0)
		if status.queued > 1 or (status.queued == 1 and not status.building):
			text += "  x%d" % status.queued
		row.button.text = text
		row.bar.value = 1.0 if status.ready > 0 else status.progress
