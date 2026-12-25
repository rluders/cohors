@tool
@icon("res://addons/cohors/icons/entity_registry.svg")
class_name EntityRegistry
extends Node
## EntityRegistry (C-02, M1-02): the one identity service of a world. It assigns EntityIds (C-01),
## reuses free indices with a new generation, and resolves IDs to entities.
##
## Identity infrastructure only, not a gameplay manager and not an autoload: put one in each world
## scene. Entities find it with EntityRegistry.find_for(node), via the GROUP group. In the Node-based
## phase it keeps a reference per entity; data-oriented storage replaces that in M4-02.
##
## Index reuse: a freed index is handed out again with the next generation, so a stale ID never
## resolves to the new occupant. A slot whose generation reached EntityId.MAX_GENERATION is retired
## instead of wrapping, so a wrapped ID can never alias a live one.

const GROUP := &"cohors_entity_registry"

## Optional channel for E-01: ENTITY_SPAWNED on each new registration, ENTITY_DESPAWNED on each
## unregistration, with the ID as the subject.
@export var events: EventChannel

## Current generation per index; 0 means never issued.
var _generations: PackedInt64Array = []
## Entity per index; null when free (or freed).
var _entities: Array[Object] = []
## Instance id of the entity per index; 0 when the slot is free. Occupancy survives the entity being
## freed, so its ID can still be unregistered.
var _instance_ids: PackedInt64Array = []
## Free indices, reused last-freed first.
var _free: Array[int] = []
## instance id → EntityId, so an entity is never registered twice.
var _ids_by_instance := {}
var _live := 0


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	var registries := get_tree().get_nodes_in_group(GROUP)
	if registries.size() > 1:
		push_warning("EntityRegistry: %d registries in the tree; use one per world (%s)" % [registries.size(), get_path()])


## The registry of `node`'s world, or null with one warning when there is none.
static func find_for(node: Node) -> EntityRegistry:
	if node == null or not node.is_inside_tree():
		return null
	var registry := node.get_tree().get_first_node_in_group(GROUP) as EntityRegistry
	if registry == null and not node.get_tree().has_meta(&"cohors_registry_missing_warned"):
		node.get_tree().set_meta(&"cohors_registry_missing_warned", true)
		push_warning("EntityRegistry: no registry in the scene; entities stay unregistered. Add an EntityRegistry node to the world.")
	return registry


## Registers `entity` and returns its EntityId. An entity already registered keeps its ID. Returns
## EntityId.INVALID when no index is left.
func register(entity: Object) -> int:
	if entity == null:
		push_error("EntityRegistry: cannot register null")
		return EntityId.INVALID
	var existing: int = _ids_by_instance.get(entity.get_instance_id(), EntityId.INVALID)
	if existing != EntityId.INVALID:
		return existing
	var index: int
	if not _free.is_empty():
		index = _free.pop_back()
		_generations[index] = EntityId.next_generation(_generations[index])
	else:
		index = _generations.size()
		if index > EntityId.MAX_INDEX:
			push_error("EntityRegistry: no free entity index left")
			return EntityId.INVALID
		_generations.append(EntityId.FIRST_GENERATION)
		_entities.append(null)
		_instance_ids.append(0)
	_entities[index] = entity
	_instance_ids[index] = entity.get_instance_id()
	var id := EntityId.pack(index, _generations[index])
	_ids_by_instance[entity.get_instance_id()] = id
	_live += 1
	_emit(GameEvents.ENTITY_SPAWNED, id)
	return id


## Unregisters `id`. Returns false for an invalid, stale, or unknown ID.
func unregister(id: int) -> bool:
	if not contains(id):
		return false
	var index := EntityId.index_of(id)
	_ids_by_instance.erase(_instance_ids[index])
	_entities[index] = null
	_instance_ids[index] = 0
	_live -= 1
	if _generations[index] < EntityId.MAX_GENERATION:
		_free.append(index)
	_emit(GameEvents.ENTITY_DESPAWNED, id)
	return true


## True when `id` is the current, live ID of its index.
func contains(id: int) -> bool:
	if not EntityId.is_valid(id):
		return false
	var index := EntityId.index_of(id)
	return index < _generations.size() and _generations[index] == EntityId.generation_of(id) and _instance_ids[index] != 0


## The entity for `id`, or null when the ID is invalid, stale, unknown, or its entity was freed.
func resolve(id: int) -> Object:
	if not contains(id):
		return null
	var entity: Object = _entities[EntityId.index_of(id)]
	return entity if is_instance_valid(entity) else null


## The ID of `entity`, or EntityId.INVALID when it is not registered.
func id_of(entity: Object) -> int:
	if entity == null:
		return EntityId.INVALID
	return _ids_by_instance.get(entity.get_instance_id(), EntityId.INVALID)


## A read-only view for code that must not mutate the registry (validators).
func view() -> EntityRegistryView:
	return EntityRegistryView.new(self)


func live_count() -> int:
	return _live


## Every live ID in ascending index order (deterministic).
func live_ids() -> Array[int]:
	var ids: Array[int] = []
	for index in _instance_ids.size():
		if _instance_ids[index] != 0:
			ids.append(EntityId.pack(index, _generations[index]))
	return ids


func _get_configuration_warnings() -> PackedStringArray:
	var count := 0
	var root := _scene_root()
	for node in [root] + root.find_children("*", "", true, false):
		if node is EntityRegistry:
			count += 1
	if count > 1:
		return PackedStringArray(["This scene has %d EntityRegistry nodes; a world needs exactly one." % count])
	return PackedStringArray()


func _scene_root() -> Node:
	if owner != null:
		return owner
	var node: Node = self
	while node.get_parent() != null and not node.get_parent() is Window:
		node = node.get_parent()
	return node


func _emit(event_name: StringName, id: int) -> void:
	if events != null:
		events.emit(GameEvent.create(event_name, id))
