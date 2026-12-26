extends RefCounted
class_name TargetAcquisitionFeed
## Target acquisition for Node entities (#339): the one TargetAcquisitionBridge of a world plus the entity nodes
## it decides about. AttackComponents with a stance other than passive join it (`AttackComponent.acquisition`);
## the host calls `step(entities, tick)` once per simulation tick with every entity that can fight or be attacked.
## The step publishes the target table, runs one batched bridge step for every unit (ADR-009) and hands each
## component its decision, so idle units acquire, attack, chase and return without game code.
##
## The table holds the entities with a live DamageableComponent and an EntityId: ground position ((x, z) in 3D,
## (x, y) in 2D), team, TargetLayers.of and the extent (#380, TargetExtents), so scan, leash and weapon range reach
## the edge of a building. Visibility fails closed like the bridge's: call `reveal_all()` or
## `set_vision(grid)` first. A downed entity (DownedComponent, #455) is left out of the table unless it is
## `targetable_while_downed`, and a downed unit gets no decision: it stops (IDLE) until it is back.

## The bridge this feed drives; use it for settings such as `scan_interval`.
var bridge := TargetAcquisitionBridge.new()

# AttackComponent -> the EntityId it is registered under (EntityId.INVALID until its owner has one).
var _components: Dictionary = {}
# EntityId -> entity Node, from the last step.
var _entities: Dictionary = {}


## Every team sees every entity (no fog of war).
func reveal_all() -> void:
	bridge.reveal_all()


## Targets are filtered by what `vision` shows the attacker's team.
func set_vision(vision: VisionGrid) -> void:
	bridge.set_vision(vision)


## The entity node with `id` in the last step, or null.
func entity(id: int) -> Node:
	var node: Node = _entities.get(id)
	return node if node != null and is_instance_valid(node) else null


## Called by AttackComponent: drive `component` from the next step on. Its settings are read again on every call.
func add_component(component: AttackComponent) -> void:
	var id: int = _components.get(component, EntityId.INVALID)
	_components[component] = id
	if EntityId.is_valid(id):
		bridge.set_unit(id, component.acquisition_settings())


## Called by AttackComponent: stop driving `component`.
func remove_component(component: AttackComponent) -> void:
	var id: int = _components.get(component, EntityId.INVALID)
	if EntityId.is_valid(id):
		bridge.remove_unit(id)
	_components.erase(component)


## Reports that `attacker` hit the unit `id`: it returns fire on the next step (AttackComponent calls this).
func notify_attacked(id: int, attacker: int) -> void:
	bridge.notify_attacked(id, attacker)


## One acquisition step: publishes `entities` (Nodes; invalid, dead, unregistered and downed ones are skipped), updates
## every component's unit and hands it its decision. Call it once per simulation tick with a growing `tick`.
func step(entities: Array, tick: int) -> void:
	_entities.clear()
	var ids := PackedInt64Array()
	var ground := PackedVector2Array()
	var teams := PackedInt32Array()
	var layers := PackedInt32Array()
	var radii := PackedFloat32Array()
	var sizes := PackedVector2Array()
	for node: Variant in entities:
		if not (node is Node) or not is_instance_valid(node):
			continue
		var id := BaseComponent.entity_id_of(node)
		var health := BaseComponent.find_on(node, DamageableComponent) as DamageableComponent
		if not EntityId.is_valid(id) or health == null or not health.is_alive() or not DownedComponent.is_targetable(node):
			continue
		_entities[id] = node
		ids.append(id)
		ground.append(AttackComponent._ground_of(node))
		teams.append(AttackComponent._team_of(node))
		layers.append(TargetLayers.of(node))
		radii.append(TargetExtents.radius_of(node))
		sizes.append(TargetExtents.size_of(node))
	bridge.set_targets(ids, ground, teams, layers)
	bridge.set_target_extents(radii, sizes)
	_sync_components()
	var decisions := bridge.step(tick)
	var stepped: PackedInt64Array = decisions["ids"]
	var by_id := {}
	# A snapshot: an IDLE handed out below can make a listener remove a component.
	for component: AttackComponent in _components.keys():
		if not _components.has(component) or not is_instance_valid(component):
			continue
		if DownedComponent.is_entity_downed(component.owner):
			component.follow_acquisition(UnitStances.Action.IDLE, null, Vector2.ZERO)
			continue
		by_id[_components[component]] = component
	for i in stepped.size():
		var component: AttackComponent = by_id.get(stepped[i])
		if component == null:
			continue
		# Checked again per decision: an earlier attack of this batch can put the attacker or the target down.
		var target: Node = entity(decisions["targets"][i])
		if DownedComponent.is_entity_downed(component.owner) or (target != null and not DownedComponent.is_targetable(target)):
			component.follow_acquisition(UnitStances.Action.IDLE, null, Vector2.ZERO)
			continue
		component.follow_acquisition(decisions["actions"][i], target, decisions["move_to"][i])


# Components register under their owner's current EntityId; an owner without one (not registered yet, or gone) waits.
func _sync_components() -> void:
	for component: AttackComponent in _components.keys():
		if not is_instance_valid(component):
			_components.erase(component)
			continue
		var id := BaseComponent.entity_id_of(component.owner)
		var registered: int = _components[component]
		if id == registered:
			continue
		if EntityId.is_valid(registered):
			bridge.remove_unit(registered)
		_components[component] = id
		if EntityId.is_valid(id):
			bridge.set_unit(id, component.acquisition_settings())
