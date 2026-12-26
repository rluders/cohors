@tool
@icon("res://addons/cohors/icons/collectable.svg")
extends BaseComponent
class_name CollectableComponent
## A resource node on an entity (C-17, M6-04). The amounts live in the C# ResourceEconomy
## (dotnet/Economy); this node registers its owner there, forwards collection, keeps the pre-M6
## signals for one milestone, and emits E-05 on `channel` when one is assigned.
##
## A resource node is world state that gives resources up and runs out. A stockpile or player wallet
## (ResourceStock) holds what an owner already has and has a capacity; use collect_into() to move
## from one to the other. See docs/architecture/economy.md.

## Loaded by path on purpose, not as `EconomyModule.new()`: in a fresh project Godot can compile this
## addon script before the C# global classes are registered (#370, #371). Games use the class name.
const ECONOMY_SCRIPT := "res://addons/cohors/dotnet/Economy/EconomyModule.cs"

## Emitted when resources are collected; `amount` is what was actually taken (> 0).
signal on_collected(amount: int)
## Emitted once, when the node reaches zero.
signal on_depleted()

## Type of resource this component manages (gold or wood)
@export_enum("gold", "wood") var resource_type: String = "gold"
## Amount at start. After the component is ready this is the amount remaining; change it only
## through collect() and deplete().
@export_range(0, 1000, 1, "or_greater") var resource_amount: int = 1000:
	get:
		return _economy.remaining(_node_id) if _registered else _initial_amount
	set(value):
		if _registered:
			push_warning("CollectableComponent.resource_amount is read-only once ready; use collect()")
			return
		_initial_amount = maxi(value, 0)
## Optional channel that receives RESOURCE_COLLECTED and RESOURCE_DEPLETED.
@export var channel: EventChannel

## Whether the node is empty (read-only).
var is_depleted: bool:
	get:
		return resource_amount <= 0

var _initial_amount: int = 1000
var _economy: RefCounted
var _node_id: int = EntityId.INVALID
var _registered := false

static var _local_ids := 0


func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	if _economy == null:
		use_economy(load(ECONOMY_SCRIPT).new())


## Binds a shared EconomyModule instead of this component's own; call before the node is ready or
## at any time before the first collect. Re-registers the node in the new economy.
func use_economy(economy: RefCounted) -> void:
	var amount := resource_amount
	if _registered:
		_economy.remove_node(_node_id)
		_economy.resource_collected.disconnect(_on_economy_collected)
		_economy.resource_depleted.disconnect(_on_economy_depleted)
	_economy = economy
	_node_id = _resolve_id()
	_registered = _economy.add_node(_node_id, resource_type, amount)
	if _registered:
		_economy.resource_collected.connect(_on_economy_collected)
		_economy.resource_depleted.connect(_on_economy_depleted)


## Rebinds the node to its entity's EntityId, keeping the amount. A collectable saved in the scene is
## ready before its entity registers and binds a local ID; the entity calls this once it has an ID, so
## the node ID and the events' subject are the entity's (#396 review).
func refresh_node_id() -> void:
	if _economy == null:
		return
	var entity := _find_entity()
	if entity == null or not EntityId.is_valid(entity.entity_id) or entity.entity_id == _node_id:
		return
	use_economy(_economy)


## The EntityId of the entity this node belongs to (EntityId.INVALID before it is ready).
func get_node_id() -> int:
	return _node_id


## Removes up to `amount` and returns what was actually taken: the request when enough remains,
## the rest otherwise, 0 for zero, negative, or depleted. `collector` is the collecting entity's ID.
func collect(amount: int, collector: int = EntityId.INVALID) -> int:
	if not _registered:
		return 0
	return _economy.extract(_node_id, resource_type, amount, collector)


## Moves up to `amount` into a stock (handle from EconomyModule.create_stock), limited by the stock's
## room. The node only loses what the stock accepted.
func collect_into(stock: int, amount: int, collector: int = EntityId.INVALID) -> int:
	if not _registered:
		return 0
	return _economy.extract_into(_node_id, resource_type, stock, amount, collector, -1)


## Empties the node; emits on_collected for what it held, then on_depleted.
func deplete() -> void:
	if _registered:
		_economy.deplete(_node_id, EntityId.INVALID)


func _resolve_id() -> int:
	var entity := _find_entity()
	if entity != null and EntityId.is_valid(entity.entity_id):
		return entity.entity_id
	# Standalone node (no entity or no registry): a local ID that never collides within this process.
	_local_ids += 1
	return EntityId.pack(_local_ids, EntityId.FIRST_GENERATION)


func _on_economy_collected(node: int, type: String, amount: int, remaining: int, collector: int) -> void:
	if node != _node_id:
		return
	on_collected.emit(amount)
	if channel != null:
		channel.emit(GameEvent.create(GameEvents.RESOURCE_COLLECTED, node, collector, null,
				{"resource_type": type, "amount": amount, "remaining": remaining}))


func _on_economy_depleted(node: int, type: String) -> void:
	if node != _node_id:
		return
	on_depleted.emit()
	if channel != null:
		channel.emit(GameEvent.create(GameEvents.RESOURCE_DEPLETED, node, EntityId.INVALID, null,
				{"resource_type": type}))


func _find_entity() -> Node:
	var entity := owner if owner != null else get_parent()
	while entity != null and not BaseComponent.is_entity(entity):
		entity = entity.get_parent()
	return entity
