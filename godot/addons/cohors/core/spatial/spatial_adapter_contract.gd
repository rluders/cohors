class_name SpatialAdapterContract
extends RefCounted
## ISpatialAdapter (C-03, M0-08): how simulation code reads and writes an entity's transform without
## knowing whether the host is a Node2D or a Node3D.
##
## The contract is a method set, not a base class, so GDScript and C# implementations can both
## conform. The simulation works on a 2D plane: positions and forward directions are Vector2.
## A Node2D maps the plane to (x, y); a Node3D maps it to (x, z) and keeps its own height (y).
## Positions are global.
##
##   get_dimension() -> int                 SpatialDimension.DIM_2D or DIM_3D, fixed per adapter
##   get_host() -> Node                     the node the adapter reads and writes
##   get_sim_position() -> Vector2          host global position on the simulation plane
##   set_sim_position(Vector2) -> void      moves the host; 3D keeps its height
##   get_forward() -> Vector2               normalized facing on the plane; Vector2.ZERO if undefined
##   apply_transform(Vector2, Vector2) -> void
##                                          sets position and, when the direction is non-zero, facing
##
## Facing: a Node2D faces its +X axis (rotation 0 faces Vector2.RIGHT) and always has a facing; a Node3D
## faces -Z (Godot's forward) projected onto the XZ plane, which is undefined when it looks straight up
## or down.

const METHODS: Array[String] = [
	"get_dimension",
	"get_host",
	"get_sim_position",
	"set_sim_position",
	"get_forward",
	"apply_transform",
]


## Returns the contract methods the object does not implement.
static func missing_methods(adapter: Object) -> PackedStringArray:
	var missing: PackedStringArray = []
	for method in METHODS:
		if adapter == null or not adapter.has_method(method):
			missing.append(method)
	return missing
