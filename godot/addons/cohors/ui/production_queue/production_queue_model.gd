class_name ProductionQueueModel
extends RefCounted
## What a ProductionQueue shows (#414), without rendering: the queue of one selected producer, its items
## (kind, name and icon), the progress of the head item, whether the head waits for population (#343), and
## the rally point (#344).
##
## The producer is the first entity of the selection, in selection order, whose `Components` hold a
## ProductionComponent (BaseComponent.find_on); none shows nothing. Its sources, through signals and events only:
## - `SelectionManager.selection_changed` picks the producer (read once at bind());
## - the producer's own signals: production_queued, production_started, production_completed,
##   production_cancelled, item_completed, item_cancelled and queue_reset read its queue again (get_count, get_entry,
##   get_item, get_scene); production_progress sets the head's progress; production_blocked marks the head as
##   held; rally_changed the rally. The model reads the component only in answer to them;
## - the producer leaving: the component's `tree_exiting` (the building was destroyed, despawned or freed;
##   its children leave the tree with it) and, on the context's `combat_channel`, ENTITY_DESTROYED of the
##   producer (a building that stays in the tree while it dies). Either releases every connection to it at
##   once. After an ENTITY_DESTROYED the model shows the next producer the selection holds, if any; after a tree
##   exit, the next one the selection names (the SelectionManager drops the leaving entity and signals).
##
## Items: an item queued from a CatalogEntry (request_entry) is that entry; a request_item() key is the
## catalog entry of that id when there is one, else the key; a request() scene is the catalog entry that
## makes it, else the scene file's name. Names and icons come from the entry (HudContext.kind_name()).
##
## Cancel (cancel()) is ProductionComponent.cancel(index), and returns what it reports: the refund it pays
## out (0 for an item it charged itself: it gave floor(charge * cancel_refund_fraction) of each type back to
## the stock already, see get_refund()), or -1 when there is no such item.
##
## A producer whose entity has a DamageableComponent that is no longer alive is skipped, at bind(), at every
## selection change and right after the shown producer's ENTITY_DESTROYED, so a destroyed building that stays in the
## tree is never shown again and the next selected producer shows at once.
##
## Rally (begin_rally()): the next world click sets it, through the context's CommandManager targeting
## (`begin_targeting(Command.MOVE)`, #408). The MOVE reaches the selected producer's `_on_command_issued`
## (BuildingEntity forwards it to ProductionComponent.apply_command), the same path as a right click.

## Another producer, or none: everything was read again.
signal producer_changed
## The producer's items or its blocked state changed.
signal queue_changed
## The head item's progress changed.
signal progress_changed
## The producer's rally point changed.
signal rally_changed

## The kind of an item nothing else names.
const DEFAULT_KIND := &"item"

var context: HudContext
## The producer shown, or null.
var producer: ProductionComponent
## The producer's EntityId, or EntityId.INVALID.
var producer_id := EntityId.INVALID

var _widget := "ProductionQueue"
var _selection: SelectionManager
var _combat: EventChannel
var _registry: EntityRegistry
var _kinds: Array[StringName] = []
var _entries: Array[CatalogEntry] = []
var _charges: Array[Dictionary] = [] # what each item was charged (ProductionComponent.get_charge)
var _progress := 0.0
var _blocked := false
var _rally := {}
var _connections := {} # signal name -> the Callable connected on `producer`


## Binds to `hud` (null unbinds) and shows the selection's producer. Returns false, with
## HudContext.require's warning, when the context has no selection (the model then shows nothing).
func bind(hud: HudContext, widget := "ProductionQueue") -> bool:
	release()
	context = hud
	_widget = widget
	if hud == null:
		producer_changed.emit()
		return false
	var ok := hud.require(widget, [&"selection"] as Array[StringName])
	_selection = hud.selection
	_combat = hud.combat_channel
	if _combat != null:
		_combat.subscribe(_on_combat_event)
	if _selection != null:
		_selection.selection_changed.connect(_on_selection_changed)
		_show(_find_producer(_selection.get_selected_ids()))
	else:
		producer_changed.emit()
	return ok


## Disconnects from every source and shows no producer.
func release() -> void:
	_untrack()
	if _selection != null and is_instance_valid(_selection) and _selection.selection_changed.is_connected(_on_selection_changed):
		_selection.selection_changed.disconnect(_on_selection_changed)
	if _combat != null:
		_combat.unsubscribe(_on_combat_event)
	_selection = null
	_combat = null
	_registry = null
	context = null


func has_producer() -> bool:
	return producer != null


func get_item_count() -> int:
	return _kinds.size()


## The kind of the item at `index` (0 = in progress): a catalog entry id, a request_item() key, or a scene name.
func get_item_kind(index: int) -> StringName:
	return _kinds[index]


## The catalog entry of the item at `index`, or null.
func get_item_entry(index: int) -> CatalogEntry:
	return _entries[index]


## The item's name: its catalog entry's display_name, else its kind, capitalized.
func get_item_name(index: int) -> String:
	var entry := _entries[index]
	if entry != null and not entry.display_name.is_empty():
		return entry.display_name
	return String(_kinds[index]).capitalize()


## The item's icon (its catalog entry's), or null.
func get_item_icon(index: int) -> Texture2D:
	var entry := _entries[index]
	return entry.icon if entry != null else null


## What cancelling the item at `index` gives back to the stock, per resource type ({type: amount}):
## floor(amount * cancel_refund_fraction) of what the queue charged for it (ProductionComponent.get_charge:
## the entry's cost, or a request_item() charge). Empty for an item that was charged nothing.
func get_refund(index: int) -> Dictionary:
	var refund := {}
	if producer == null:
		return refund
	var charge := _charges[index]
	for type: String in charge:
		var amount := floori(charge[type] * producer.cancel_refund_fraction)
		if amount > 0:
			refund[type] = amount
	return refund


## "Footman (in progress). Click to cancel: refunds 40 gold." The head item says "(in progress)", or
## "(waits for population)" while it is held.
func get_item_tooltip(index: int) -> String:
	var state := ""
	if index == 0:
		state = " (waits for population)" if _blocked else " (in progress)"
	var refund := get_refund(index)
	var parts := PackedStringArray()
	for type: String in refund:
		parts.append("%d %s" % [refund[type], type])
	var cancel := "Click to cancel: refunds %s." % ", ".join(parts) if not parts.is_empty() else "Click to cancel."
	return "%s%s. %s" % [get_item_name(index), state, cancel]


## The head item's progress, 0..1 (0 while nothing is in progress).
func get_progress() -> float:
	return _progress


## True while the head item waits for population capacity (#343).
func is_blocked() -> bool:
	return _blocked


## The rally as ProductionComponent.get_rally() gives it (a copy); empty without a producer.
func get_rally() -> Dictionary:
	return _rally.duplicate()


## "No rally", "Rally: ground", or "Rally: <the target's kind name>" for an entity rally; "" without a producer.
func get_rally_text() -> String:
	if producer == null:
		return ""
	match _rally.get("kind", ProductionComponent.RALLY_NONE):
		ProductionComponent.RALLY_POINT:
			return "Rally: ground"
		ProductionComponent.RALLY_ENTITY:
			var target: int = _rally.get("target", EntityId.INVALID)
			var node: Node = _get_registry().resolve(target) as Node if _get_registry() != null else null
			var kind := context.kind_for(target, node, &"") if context != null else &""
			return "Rally: %s" % (context.kind_name(kind) if not kind.is_empty() else "unit")
	return "No rally"


## True when begin_rally() can start: a producer is shown and the context has a CommandManager.
func can_set_rally() -> bool:
	return producer != null and context != null and context.has_module(&"commands")


## Starts rally targeting: the next world click sets the producer's rally (see the class notes). Returns false
## without a producer or, with HudContext.require's warning, without a CommandManager.
func begin_rally() -> bool:
	if producer == null or context == null:
		return false
	if not context.require(_widget, [&"commands"] as Array[StringName]):
		return false
	return context.commands.begin_targeting(Command.MOVE)


## Cancels the item at `index` (0 = in progress): ProductionComponent.cancel(index), whose return is
## returned (see the class notes); -1 without a producer or such an item.
func cancel(index: int) -> int:
	if producer == null:
		return -1
	return producer.cancel(index)


func _on_selection_changed(ids: Array[int]) -> void:
	var found := _find_producer(ids)
	if found.get("component") != producer:
		_show(found)


func _find_producer(ids: Array[int], skip: int = EntityId.INVALID) -> Dictionary:
	if _get_registry() == null:
		return {}
	for id in ids:
		if id == skip:
			continue
		var entity := _registry.resolve(id) as Node
		var component := BaseComponent.find_on(entity, ProductionComponent) as ProductionComponent
		if component != null and not _is_dead(entity):
			return {"component": component, "id": id}
	return {}


func _show(found: Dictionary) -> void:
	_untrack()
	var component: ProductionComponent = found.get("component")
	if component != null:
		producer = component
		producer_id = found["id"]
		_connect(&"production_queued", _on_queue_signal.unbind(2))
		_connect(&"production_started", _on_queue_signal.unbind(1))
		_connect(&"production_completed", _on_queue_signal.unbind(3))
		_connect(&"production_cancelled", _on_queue_signal.unbind(2))
		_connect(&"item_completed", _on_queue_signal.unbind(2))
		_connect(&"item_cancelled", _on_queue_signal.unbind(2))
		_connect(&"queue_reset", _on_queue_signal)
		_connect(&"production_progress", _on_progress)
		_connect(&"production_blocked", _on_blocked)
		_connect(&"rally_changed", _on_rally_changed)
		_connect(&"tree_exiting", _on_producer_leaving)
		_read_queue()
		_rally = producer.get_rally()
	producer_changed.emit()


func _connect(signal_name: StringName, callable: Callable) -> void:
	producer.connect(signal_name, callable)
	_connections[signal_name] = callable


func _untrack() -> void:
	if producer != null and is_instance_valid(producer):
		for signal_name: StringName in _connections:
			if producer.is_connected(signal_name, _connections[signal_name]):
				producer.disconnect(signal_name, _connections[signal_name])
	_connections.clear()
	producer = null
	producer_id = EntityId.INVALID
	_kinds.clear()
	_entries.clear()
	_charges.clear()
	_progress = 0.0
	_blocked = false
	_rally = {}


func _read_queue() -> void:
	var count := producer.get_count()
	_kinds.resize(count)
	_entries.resize(count)
	_charges.resize(count)
	for i in count:
		var entry := producer.get_entry(i)
		var kind := entry.id if entry != null else producer.get_item(i)
		if entry == null and kind.is_empty():
			kind = _kind_of_scene(producer.get_scene(i))
		if entry == null and context != null:
			entry = context.entry_for(kind)
		_kinds[i] = kind
		_entries[i] = entry
		_charges[i] = producer.get_charge(i)
	_progress = producer.get_progress() if count > 0 else 0.0
	_blocked = producer.is_population_blocked()


# True when `entity` has a DamageableComponent that is no longer alive (destroyed, still in the tree).
static func _is_dead(entity: Node) -> bool:
	var damageable := BaseComponent.find_on(entity, DamageableComponent) as DamageableComponent
	return damageable != null and not damageable.is_alive()


# The catalog entry that makes `scene` (matched by the resource, so an in-memory scene with no path counts too),
# else the scene file's name, else DEFAULT_KIND.
func _kind_of_scene(scene: PackedScene) -> StringName:
	if scene == null:
		return DEFAULT_KIND
	if context != null and context.catalog != null:
		for entry in context.catalog.entries:
			if entry != null and entry.scene == scene:
				return entry.id
	if scene.resource_path.is_empty():
		return DEFAULT_KIND
	return StringName(scene.resource_path.get_file().get_basename())


func _on_queue_signal() -> void:
	_read_queue()
	queue_changed.emit()


func _on_progress(_scene: PackedScene, progress: float) -> void:
	if progress == _progress:
		return
	_progress = progress
	progress_changed.emit()


func _on_blocked(_scene: PackedScene) -> void:
	if _blocked:
		return
	_blocked = true
	queue_changed.emit()


func _on_rally_changed(rally: Dictionary) -> void:
	_rally = rally.duplicate()
	rally_changed.emit()


# The component leaves the tree (its building was destroyed, despawned or freed): let go of it now.
func _on_producer_leaving() -> void:
	_untrack()
	producer_changed.emit()


func _on_combat_event(event: GameEvent) -> void:
	if event.name == GameEvents.ENTITY_DESTROYED and producer != null and event.subject == producer_id:
		# The selection may still list the wreck and another producer: show that one now, not at the next change.
		var ids: Array[int] = _selection.get_selected_ids() if _selection != null and is_instance_valid(_selection) else []
		_show(_find_producer(ids, event.subject))


func _get_registry() -> EntityRegistry:
	if _registry == null or not is_instance_valid(_registry):
		_registry = EntityRegistry.find_for(_selection) if _selection != null and is_instance_valid(_selection) and _selection.is_inside_tree() else null
	return _registry
