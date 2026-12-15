class_name BuiltinModules
extends RefCounted
## Descriptions of the modules the framework ships today (M1-05). Description only: registering them
## does not change how the prototype features behave. Names that are not GameEvents constants yet are
## the catalogued event names their owning tasks will add (E-04..E-07).

const PROTOTYPE_BACKEND := &"prototype"


static func specs() -> Array[ModuleSpec]:
	var list: Array[ModuleSpec] = [
		_spec(&"selection", "Selection", "Box and click selection of units.",
			[], [], [GameEvents.ENTITY_SELECTED, GameEvents.ENTITY_DESELECTED, GameEvents.SELECTION_CHANGED]),
		_spec(&"command", "Commands", "Turns player input into orders for the selected units.",
			[&"selection"], [GameEvents.SELECTION_CHANGED], [GameEvents.ORDER_ISSUED, GameEvents.ORDER_COMPLETED, GameEvents.ORDER_FAILED]),
		_spec(&"vision", "Vision", "Unit sight, fog of war, and the minimap.",
			[], [GameEvents.ENTITY_SPAWNED, GameEvents.ENTITY_DESPAWNED], [&"vision_changed", &"entity_revealed", &"entity_hidden"]),
		_spec(&"construction", "Construction", "Building placement and production queues.",
			[&"command", &"resource"], [GameEvents.ORDER_ISSUED], [&"production_queued", &"production_started", &"production_progress", &"production_completed"]),
		_spec(&"combat", "Combat", "Attacks, projectiles, and damage.",
			[&"command"], [GameEvents.ORDER_ISSUED], [&"damage_applied", &"entity_destroyed"]),
		_spec(&"resource", "Resources", "Collectable resource nodes and gathering.",
			[&"command"], [GameEvents.ORDER_ISSUED], [&"resource_collected", &"resource_depleted"]),
	]
	return list


static func _spec(module_id: StringName, display: String, about: String, deps: Array[StringName],
		module_inputs: Array[StringName], module_outputs: Array[StringName]) -> ModuleSpec:
	var spec := ModuleSpec.create(module_id, deps, module_inputs, module_outputs)
	spec.display_name = display
	spec.description = about
	spec.backends = [PROTOTYPE_BACKEND]
	spec.backend = PROTOTYPE_BACKEND
	return spec
