class_name EntityRegistryView
extends RefCounted
## A read-only view of an EntityRegistry (C-02) for code that must not change the world, such as
## command validators (M1-09). It exposes lookups only; it has no register or unregister.

var _registry: EntityRegistry


func _init(registry: EntityRegistry) -> void:
	_registry = registry


func contains(id: int) -> bool:
	return _registry != null and _registry.contains(id)


func resolve(id: int) -> Object:
	return _registry.resolve(id) if _registry != null else null


func id_of(entity: Object) -> int:
	return _registry.id_of(entity) if _registry != null else EntityId.INVALID


func live_ids() -> Array[int]:
	return _registry.live_ids() if _registry != null else ([] as Array[int])
