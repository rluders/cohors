class_name TargetExtents
## Target extents (#380), the GDScript side of the C# TargetExtent: the ground-plane shape an entity occupies, so
## attack range, target acquisition, the leash, the line of fire and area damage (#447, AreaDamageBridge.
## set_target_extents) are measured to its nearest point instead of its origin. A melee unit beside a wall then
## reaches a building whose centre lies metres behind it, and a blast on the wall damages it.
##
## An entity declares its extent with two properties, read with `radius_of` and `size_of`:
## - `target_radius` (float): a circle around the entity, for units. 0 is a point.
## - `target_size` (Vector2): a rectangle centred on the entity, aligned with the ground axes, full width and depth
##   ((x, z) in 3D, (x, y) in 2D), for building footprints. Vector2.ZERO is no rectangle.
## Both set give the rectangle grown by the radius. BaseEntity and UnitEntity2D export both; any other node may
## declare them too. An entity without them is a point, so range is measured to its position as before.


## The extent radius of `entity`: its `target_radius`, or 0 when it has none.
static func radius_of(entity: Object) -> float:
	if entity != null and is_instance_valid(entity) and &"target_radius" in entity:
		return float(entity.get(&"target_radius"))
	return 0.0


## The extent rectangle of `entity`: its `target_size`, or Vector2.ZERO when it has none.
static func size_of(entity: Object) -> Vector2:
	if entity != null and is_instance_valid(entity) and &"target_size" in entity:
		var size: Variant = entity.get(&"target_size")
		if size is Vector2:
			return size
	return Vector2.ZERO
