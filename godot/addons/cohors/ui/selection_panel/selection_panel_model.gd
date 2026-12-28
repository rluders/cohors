class_name SelectionPanelModel
extends RefCounted
## What a SelectionPanel shows (#413), without rendering: the selected units as cards, and for a single unit
## its name, icon, health, shield, stance, order and current target.
##
## Its sources are the HudContext's modules, through their signals and events only:
## - `SelectionManager.selection_changed` for the selection (read once at bind());
## - the context's `combat_channel` (E-04): a DAMAGE_APPLIED, DAMAGE_ABSORBED, SHIELD_BROKEN, SHIELD_RESTORED,
##   MAX_HEALTH_CHANGED, ENTITY_DOWNED or ENTITY_RESCUED of a shown unit reads its health and shield again;
##   ENTITY_DESTROYED drops it from the cards (it stays out while the selection still lists it) and clears it as
##   anyone's target;
## - the context's `orders_channel` (E-03), optional: ORDER_ISSUED sets the order (`payload.command`) and its
##   target (`other`) of each recipient (`payload.recipients`, or the subject); ORDER_COMPLETED, ORDER_CANCELLED
##   and ORDER_EXECUTION_FAILED clear it, except the end of the order that was running when a newer one was issued
##   (`payload.order_id` of its ORDER_STARTED): a replacement cancels the old order, and the replacement stays.
##   Orders are kept for every unit (with `HudContext.team_of`, the local
##   team's only), so a unit selected later shows the order it got before; an entry goes when its order ends,
##   when the unit is destroyed, when its node leaves the tree (despawned or freed), and, for a simulated unit,
##   at the next selection change once it is gone from the world;
## - a shown unit's AttackComponent: `stance` (redrawn on `stance_changed`), and `target_acquired` for the target
##   it picked on its own, which wins over its order's target. A target's node leaving the tree clears it as
##   anyone's target, selected or not.
## Units are Node entities found through the selection's EntityRegistry: health from their
## DamageableComponent, the shield from their ShieldComponent. A unit without one shows no bar for it; a
## simulated unit (no Node) shows its kind only. Repairs and shield regeneration send no event, so they show at
## the unit's next combat event or selection change (a broken shield coming back sends SHIELD_RESTORED).
##
## Kinds: `HudContext.kind_of(entity_id)` when it is set and returns a kind, else the id of the `HudContext.catalog`
## entry whose `scene` the unit was instanced from, else the name of that scene file, else DEFAULT_KIND. The name
## and the icon come from the catalog entry of the kind when there is one.
##
## Layouts: EMPTY (nothing selected), SINGLE (one unit: one card plus the details), MULTI (one card per unit,
## grouped by kind: kinds in the order the selection first lists them, units in selection order) and, when more
## units are selected than `max_cards`, GROUPED (one card per kind with its count; kinds beyond `max_cards` are
## counted in get_hidden_count()).
##
## Clicks (press_card) change the selection through `SelectionManager.select_ids` only: a card selects only its
## unit (a GROUPED card: its kind), Shift removes the card's units, Ctrl selects only the card's kind.

enum Layout { EMPTY, SINGLE, MULTI, GROUPED }

## The cards were rebuilt: another selection, another layout, or a shown unit was destroyed.
signal layout_changed
## One card's numbers or texts changed (health, shield, stance, order or target).
signal card_changed(index: int)

## The kind of a unit nothing else names.
const DEFAULT_KIND := &"unit"
## The combat events that change a shown unit's bars.
const HEALTH_EVENTS: Array[StringName] = [GameEvents.DAMAGE_APPLIED, GameEvents.DAMAGE_ABSORBED,
	GameEvents.SHIELD_BROKEN, GameEvents.SHIELD_RESTORED, GameEvents.MAX_HEALTH_CHANGED,
	GameEvents.ENTITY_DOWNED, GameEvents.ENTITY_RESCUED]
## The order events that end a unit's order.
const ORDER_END_EVENTS: Array[StringName] = [GameEvents.ORDER_COMPLETED, GameEvents.ORDER_CANCELLED,
	GameEvents.ORDER_EXECUTION_FAILED]


## One shown unit and the components it is read from.
class Unit:
	var id := EntityId.INVALID
	var kind := DEFAULT_KIND
	var damageable: DamageableComponent
	var shield: ShieldComponent
	var attack: AttackComponent
	var watcher: Callable
	var stance_watcher: Callable
	var health := 0
	var max_health := 0
	var shield_value := 0
	var max_shield := 0
	## The target its AttackComponent picked, or INVALID.
	var acquired := EntityId.INVALID

	func read() -> void:
		if damageable != null and is_instance_valid(damageable):
			health = damageable.current_health
			max_health = damageable.max_health
		if shield != null and is_instance_valid(shield):
			shield_value = shield.get_current()
			max_shield = shield.get_maximum()


## One card: one unit, or a kind's units in the GROUPED layout.
class Card:
	var kind := DEFAULT_KIND
	var ids: Array[int] = []


var context: HudContext
## How many cards fit; more units than this collapse into one card per kind.
var max_cards := 12

var _layout := Layout.EMPTY
var _ids: Array[int] = [] # the shown units, in selection order
var _units := {} # EntityId -> Unit
var _cards: Array[Card] = []
var _card_of := {} # EntityId -> card index
var _hidden := 0
var _destroyed := {} # EntityId -> true: destroyed while the selection still lists it
var _order_command := {} # EntityId -> StringName
var _order_target := {} # EntityId -> EntityId
var _order_watchers := {} # EntityId -> Callable on its Node's tree_exiting
var _running := {} # EntityId -> order_id of its last ORDER_STARTED
var _superseded := {} # EntityId -> order_id that was running when a newer order was issued
var _target_watchers := {} # target EntityId -> Callable on its Node's tree_exiting
var _kind_by_scene := {} # scene path -> catalog entry id
var _selection: SelectionManager
var _registry: EntityRegistry
var _view: EntityRegistryView
var _combat: EventChannel
var _orders: EventChannel


## Binds to `hud` (null unbinds) with `cards` cards at most. Reads the selection once. Returns false, with
## HudContext.require's warning, when the context has no selection (the panel then shows nothing) or no combat
## channel (the bars then show the values read at each selection change).
func bind(hud: HudContext, cards := 12, widget := "SelectionPanel") -> bool:
	release()
	context = hud
	max_cards = maxi(cards, 1)
	if hud == null:
		layout_changed.emit()
		return false
	var needs: Array[StringName] = [&"selection", &"combat_channel"]
	var ok := hud.require(widget, needs)
	if hud.catalog != null:
		for entry in hud.catalog.entries:
			if entry != null and entry.scene != null and not entry.scene.resource_path.is_empty():
				_kind_by_scene[entry.scene.resource_path] = entry.id
	_selection = hud.selection
	if _selection != null:
		_selection.selection_changed.connect(_on_selection_changed)
	_combat = hud.combat_channel
	if _combat != null:
		_combat.subscribe(_on_combat_event)
	_orders = hud.orders_channel
	if _orders != null:
		_orders.subscribe(_on_order_event)
	_show(_selection.get_selected_ids() if _selection != null else ([] as Array[int]))
	return ok


## Disconnects from every source and every unit, and shows nothing.
func release() -> void:
	if _selection != null and is_instance_valid(_selection) and _selection.selection_changed.is_connected(_on_selection_changed):
		_selection.selection_changed.disconnect(_on_selection_changed)
	if _combat != null:
		_combat.unsubscribe(_on_combat_event)
	if _orders != null:
		_orders.unsubscribe(_on_order_event)
	for unit: Unit in _units.values():
		_unwatch(unit)
	for id: int in _order_watchers.keys():
		_clear_order(id)
	for target: int in _target_watchers.keys():
		_unwatch_target(target)
	_selection = null
	_registry = null
	_view = null
	_combat = null
	_orders = null
	context = null
	_units.clear()
	_ids.clear()
	_cards.clear()
	_card_of.clear()
	_destroyed.clear()
	_order_command.clear()
	_order_target.clear()
	_running.clear()
	_superseded.clear()
	_kind_by_scene.clear()
	_hidden = 0
	_layout = Layout.EMPTY


func get_layout() -> Layout:
	return _layout


## The shown units in selection order (a destroyed unit the selection still lists is left out).
func get_ids() -> Array[int]:
	return _ids.duplicate()


func card_count() -> int:
	return _cards.size()


## The units the GROUPED layout could not fit (their kinds had no card left); 0 otherwise.
func get_hidden_count() -> int:
	return _hidden


## The card that shows `id`, or -1.
func card_of(id: int) -> int:
	return _card_of.get(id, -1)


func get_card_ids(index: int) -> Array[int]:
	return _cards[index].ids.duplicate()


func get_card_kind(index: int) -> StringName:
	return _cards[index].kind


## How many units the card stands for: 1 except in the GROUPED layout.
func get_card_count(index: int) -> int:
	return _cards[index].ids.size()


## The card's name: its catalog entry's display_name, else its kind, capitalized.
func get_card_name(index: int) -> String:
	return get_kind_name(_cards[index].kind)


## The card's icon: its catalog entry's icon, or null.
func get_card_icon(index: int) -> Texture2D:
	var entry := _entry(_cards[index].kind)
	return entry.icon if entry != null else null


## Health of the card's units (summed in the GROUPED layout).
func get_health(index: int) -> int:
	var total := 0
	for id in _cards[index].ids:
		total += (_units[id] as Unit).health
	return total


func get_max_health(index: int) -> int:
	var total := 0
	for id in _cards[index].ids:
		total += (_units[id] as Unit).max_health
	return total


## True when a unit of the card has a DamageableComponent.
func has_health(index: int) -> bool:
	for id in _cards[index].ids:
		if (_units[id] as Unit).damageable != null:
			return true
	return false


## True when a unit of the card has a ShieldComponent.
func has_shield(index: int) -> bool:
	for id in _cards[index].ids:
		if (_units[id] as Unit).shield != null:
			return true
	return false


func get_shield(index: int) -> int:
	var total := 0
	for id in _cards[index].ids:
		total += (_units[id] as Unit).shield_value
	return total


func get_max_shield(index: int) -> int:
	var total := 0
	for id in _cards[index].ids:
		total += (_units[id] as Unit).max_shield
	return total


## "35 / 40", or "" without health.
func get_health_text(index: int) -> String:
	return "%d / %d" % [get_health(index), get_max_health(index)] if has_health(index) else ""


## "20 / 40", or "" without a shield.
func get_shield_text(index: int) -> String:
	return "%d / %d" % [get_shield(index), get_max_shield(index)] if has_shield(index) else ""


## The stance of the card's first unit ("hold", ...), or "" when it has no AttackComponent.
func get_stance_text(index: int) -> String:
	var unit: Unit = _units[_cards[index].ids[0]]
	if unit.attack == null or not is_instance_valid(unit.attack):
		return ""
	return UnitStances.name_of(unit.attack.stance)


## The order of the card's first unit ("attack", "move", ...), or "" when it has none.
func get_order_text(index: int) -> String:
	return String(_order_command.get(_cards[index].ids[0], &""))


## The current target of the card's first unit: the one its AttackComponent picked, else its order's; INVALID
## when it has none, or the target was destroyed or is gone from the world.
func get_target(index: int) -> int:
	var id := _cards[index].ids[0]
	var unit: Unit = _units[id]
	var target: int = unit.acquired if EntityId.is_valid(unit.acquired) else _order_target.get(id, EntityId.INVALID)
	return target if EntityId.is_valid(target) and not _is_gone(target) else EntityId.INVALID


## The last order `id` was given that has not ended ("attack", "move", ...), shown or not; "" when none.
func get_order_of(id: int) -> String:
	return String(_order_command.get(id, &""))


## The name of get_target()'s kind, or "".
func get_target_text(index: int) -> String:
	var target := get_target(index)
	if not EntityId.is_valid(target):
		return ""
	return get_kind_name(_kind_of(target, _resolve(target)))


## The display name of `kind`: its catalog entry's display_name, else the kind capitalized.
func get_kind_name(kind: StringName) -> String:
	var entry := _entry(kind)
	if entry != null and not entry.display_name.is_empty():
		return entry.display_name
	return String(kind).capitalize()


## A click on card `index`: selects only its unit (a GROUPED card: its kind); with `shift`, removes the card's
## units; with `ctrl`, selects only its kind. Goes through SelectionManager.select_ids. Returns the ids it
## selected, or an empty array (and changes nothing) without a selection manager or for an unknown card.
func press_card(index: int, shift := false, ctrl := false) -> Array[int]:
	var next: Array[int] = []
	if _selection == null or index < 0 or index >= _cards.size():
		return next
	var card := _cards[index]
	if shift:
		for id in _ids:
			if not card.ids.has(id):
				next.append(id)
	elif ctrl or _layout == Layout.GROUPED:
		for id in _ids:
			if (_units[id] as Unit).kind == card.kind:
				next.append(id)
	else:
		next = card.ids.duplicate()
	_selection.select_ids(next)
	return next


func _on_selection_changed(ids: Array[int]) -> void:
	_show(ids)


func _show(ids: Array[int]) -> void:
	_prune_orders()
	var next: Array[int] = []
	var kept := {}
	for id in ids:
		if kept.has(id) or _destroyed.has(id):
			continue
		var unit: Unit = _units.get(id)
		if unit == null:
			unit = _watch(id)
			if unit == null:  # already dead
				_destroyed[id] = true
				continue
		else:
			unit.read()  # repair and regeneration send no event: show them at least at each selection change
		kept[id] = unit
		next.append(id)
	var dropped: Array[int] = []
	for id: int in _units:
		if not kept.has(id):
			var gone: Unit = _units[id]
			if EntityId.is_valid(gone.acquired):
				dropped.append(gone.acquired)
			_unwatch(gone)
	# A destroyed unit leaves this list once the selection no longer lists it.
	for id: int in _destroyed.keys():
		if not ids.has(id):
			_destroyed.erase(id)
	_units = kept
	_ids = next
	for target in dropped:
		_release_target(target)
	_rebuild()


func _rebuild() -> void:
	_cards.clear()
	_card_of.clear()
	_hidden = 0
	var kinds: Array[StringName] = []
	var by_kind := {}
	for id in _ids:
		var kind := (_units[id] as Unit).kind
		if not by_kind.has(kind):
			kinds.append(kind)
			by_kind[kind] = [] as Array[int]
		(by_kind[kind] as Array[int]).append(id)
	if _ids.is_empty():
		_layout = Layout.EMPTY
	elif _ids.size() == 1:
		_layout = Layout.SINGLE
	elif _ids.size() <= max_cards:
		_layout = Layout.MULTI
	else:
		_layout = Layout.GROUPED
	for kind in kinds:
		var members: Array[int] = by_kind[kind]
		if _layout == Layout.GROUPED:
			if _cards.size() >= max_cards:
				_hidden += members.size()
				continue
			var card := Card.new()
			card.kind = kind
			card.ids = members
			for id in members:
				_card_of[id] = _cards.size()
			_cards.append(card)
			continue
		for id in members:
			var single := Card.new()
			single.kind = kind
			single.ids = [id]
			_card_of[id] = _cards.size()
			_cards.append(single)
	layout_changed.emit()


func _watch(id: int) -> Unit:
	var unit := Unit.new()
	unit.id = id
	var node := _resolve(id)
	unit.kind = _kind_of(id, node)
	if node != null:
		unit.damageable = BaseComponent.find_on(node, DamageableComponent) as DamageableComponent
		unit.shield = BaseComponent.find_on(node, ShieldComponent) as ShieldComponent
		unit.attack = BaseComponent.find_on(node, AttackComponent) as AttackComponent
		if unit.damageable != null and not unit.damageable.is_alive() and not unit.damageable.is_downed():
			return null
	unit.read()
	if unit.attack != null:
		var target := unit.attack.get_acquired_target()
		unit.acquired = BaseComponent.entity_id_of(target) if target != null else EntityId.INVALID
		_watch_target(unit.acquired)
		unit.watcher = _on_target_acquired.bind(id)
		unit.attack.target_acquired.connect(unit.watcher)
		unit.stance_watcher = _on_stance_changed.bind(id)
		unit.attack.stance_changed.connect(unit.stance_watcher)
	return unit


func _unwatch(unit: Unit) -> void:
	if unit.attack != null and is_instance_valid(unit.attack):
		if unit.attack.target_acquired.is_connected(unit.watcher):
			unit.attack.target_acquired.disconnect(unit.watcher)
		if unit.attack.stance_changed.is_connected(unit.stance_watcher):
			unit.attack.stance_changed.disconnect(unit.stance_watcher)
	unit.attack = null
	unit.damageable = null
	unit.shield = null


func _on_target_acquired(target: Node, id: int) -> void:
	var unit: Unit = _units.get(id)
	if unit == null:
		return
	var previous := unit.acquired
	unit.acquired = BaseComponent.entity_id_of(target) if target != null else EntityId.INVALID
	_watch_target(unit.acquired)
	if previous != unit.acquired:
		_release_target(previous)
	_changed(id)


func _on_stance_changed(_stance: int, id: int) -> void:
	var unit: Unit = _units.get(id)
	if unit == null:
		return
	# A switch to passive drops the acquired target (target_acquired(null) says so too); read it again.
	var target := unit.attack.get_acquired_target() if unit.attack != null and is_instance_valid(unit.attack) else null
	var previous := unit.acquired
	unit.acquired = BaseComponent.entity_id_of(target) if target != null else EntityId.INVALID
	if previous != unit.acquired:
		_release_target(previous)
	_changed(id)


func _on_combat_event(event: GameEvent) -> void:
	var id := event.subject
	if event.name == GameEvents.ENTITY_DESTROYED:
		_on_destroyed(id)
		return
	if not HEALTH_EVENTS.has(event.name) or not _units.has(id):
		return
	(_units[id] as Unit).read()
	_changed(id)


func _on_destroyed(id: int) -> void:
	_clear_order(id)
	_forget_target(id)
	if not _units.has(id):
		return
	var acquired := (_units[id] as Unit).acquired
	_unwatch(_units[id])
	_units.erase(id)
	_ids.erase(id)
	_destroyed[id] = true
	_release_target(acquired)
	_rebuild()


# Nobody keeps `target` as a target any more (destroyed, or its node left the tree); its cards redraw.
func _forget_target(target: int) -> void:
	_unwatch_target(target)
	for other: int in _order_target.keys():
		if _order_target[other] == target:
			_order_target.erase(other)
			_changed(other)
	for unit: Unit in _units.values():
		if unit.acquired == target:
			unit.acquired = EntityId.INVALID
			_changed(unit.id)


# Watches `target`'s node, so its leaving the tree clears it as a target even when it is not selected.
func _watch_target(target: int) -> void:
	if not EntityId.is_valid(target) or _target_watchers.has(target):
		return
	var node := _resolve(target)
	if node == null:
		return
	var watcher := _on_target_exiting.bind(target)
	node.tree_exiting.connect(watcher, CONNECT_ONE_SHOT)
	_target_watchers[target] = watcher


func _unwatch_target(target: int) -> void:
	var watcher: Callable = _target_watchers.get(target, Callable())
	_target_watchers.erase(target)
	var node := _resolve(target) if watcher.is_valid() else null
	if node != null and node.tree_exiting.is_connected(watcher):
		node.tree_exiting.disconnect(watcher)


# Stops watching `target` once no order and no shown unit refers to it.
func _release_target(target: int) -> void:
	if not _target_watchers.has(target) or _order_target.values().has(target):
		return
	for unit: Unit in _units.values():
		if unit.acquired == target:
			return
	_unwatch_target(target)


func _on_target_exiting(target: int) -> void:
	_target_watchers.erase(target)  # one shot: already disconnected
	_forget_target(target)


func _on_order_event(event: GameEvent) -> void:
	if event.name == GameEvents.ORDER_ISSUED:
		var recipients: Array = event.payload.get("recipients", [event.subject])
		var command := StringName(str(event.payload.get("command", "")))
		for recipient: int in recipients:
			if not EntityId.is_valid(recipient) or not _is_local(recipient):
				continue
			_set_order(recipient, command, event.other)
			_changed(recipient)
	elif event.name == GameEvents.ORDER_STARTED:
		var started: Variant = event.payload.get("order_id")
		if started != null:
			_running[event.subject] = started
	elif ORDER_END_EVENTS.has(event.name):
		var ended: Variant = event.payload.get("order_id")
		if ended != null and _superseded.has(event.subject) and _superseded[event.subject] == ended:
			# The order a newer ORDER_ISSUED replaced ends: the newer one stays.
			_superseded.erase(event.subject)
			_running.erase(event.subject)
			return
		if not _order_command.has(event.subject):
			_running.erase(event.subject)
			return
		_clear_order(event.subject)
		_changed(event.subject)


# Keeps `id`'s order; a Node unit's order goes when the node leaves the tree (despawned, freed or moved).
func _set_order(id: int, command: StringName, target: int) -> void:
	_order_command[id] = command
	# The order running now (if the source reports lifecycle events) is replaced or queued behind: its end does
	# not end this one.
	if _running.has(id):
		_superseded[id] = _running[id]
	var previous: int = _order_target.get(id, EntityId.INVALID)
	if EntityId.is_valid(target):
		_order_target[id] = target
		_watch_target(target)
	else:
		_order_target.erase(id)
	if previous != target:
		_release_target(previous)
	if _order_watchers.has(id):
		return
	var node := _resolve(id)
	if node != null:
		var watcher := _on_ordered_exiting.bind(id)
		node.tree_exiting.connect(watcher, CONNECT_ONE_SHOT)
		_order_watchers[id] = watcher


func _clear_order(id: int) -> void:
	var target: int = _order_target.get(id, EntityId.INVALID)
	_order_command.erase(id)
	_order_target.erase(id)
	_running.erase(id)
	_superseded.erase(id)
	_release_target(target)
	var watcher: Callable = _order_watchers.get(id, Callable())
	_order_watchers.erase(id)
	var node := _resolve(id) if watcher.is_valid() else null
	if node != null and node.tree_exiting.is_connected(watcher):
		node.tree_exiting.disconnect(watcher)


func _on_ordered_exiting(id: int) -> void:
	_order_watchers.erase(id)  # one shot: already disconnected
	_clear_order(id)
	_changed(id)


func _changed(id: int) -> void:
	var index: int = _card_of.get(id, -1)
	if index >= 0:
		card_changed.emit(index)


# Drops the orders of simulated units gone from the world (a Node unit's order goes with its node): neither a
# live Node in the registry nor a simulated unit.
func _prune_orders() -> void:
	if _order_command.size() == _order_watchers.size() or _get_registry() == null:
		return
	var ids: Array[int] = []
	for id: int in _order_command:
		if not _order_watchers.has(id):
			ids.append(id)
	_view.prefetch(ids)
	for id in ids:
		if _is_gone(id):
			_clear_order(id)


# True when `id` is neither a live Node of the registry nor a simulated unit.
func _is_gone(id: int) -> bool:
	if _get_registry() == null:
		return false
	return _registry.resolve(id) == null and not _view.is_simulated(id)


func _resolve(id: int) -> Node:
	if _get_registry() == null:
		return null
	return _registry.resolve(id) as Node


func _get_registry() -> EntityRegistry:
	if _registry == null or not is_instance_valid(_registry):
		_registry = EntityRegistry.find_for(_selection) if _selection != null and is_instance_valid(_selection) else null
		_view = EntityRegistryView.new(_registry, _selection.simulation) if _registry != null else null
	return _registry


func _kind_of(id: int, node: Node) -> StringName:
	if context != null and context.kind_of.is_valid():
		var kind := StringName(str(context.kind_of.call(id)))
		if not kind.is_empty():
			return kind
	if node != null and not node.scene_file_path.is_empty():
		return _kind_by_scene.get(node.scene_file_path, StringName(node.scene_file_path.get_file().get_basename()))
	return DEFAULT_KIND


func _entry(kind: StringName) -> CatalogEntry:
	if context == null or context.catalog == null:
		return null
	return context.catalog.get_entry(kind)


func _is_local(entity: int) -> bool:
	if context == null:
		return false
	if not context.team_of.is_valid():
		return true
	return int(context.team_of.call(entity)) == context.local_team
