@tool
@icon("res://addons/cohors/icons/resource_spawn.svg")
class_name ResourceSpawn3D
extends Marker3D
## A resource node of a 3D map (#404): a gold mine, a tree line, a crystal field. MapDefinition.read_markers()
## copies it into the definition's resource_spawns, and validation checks that every start reaches its
## nearest spawn of each resource type. A plain marker: the game spawns the node itself.

## The resource it gives, as in CatalogEntry.cost and the economy stocks, e.g. "gold".
@export var resource_type := "":
	set(value):
		resource_type = value
		update_configuration_warnings()
## How much it holds; 0 is unlimited or game-defined.
@export_range(0, 100000, 1, "or_greater") var amount := 0
## Footprint radius on the grid plane (x, z): a unit reaches the spawn from a walkable cell within radius plus
## one cell of its position.
@export_range(0.0, 64.0, 0.01, "or_greater") var radius := 0.0


func _get_configuration_warnings() -> PackedStringArray:
	return PackedStringArray(["set resource_type"]) if resource_type.is_empty() else PackedStringArray()
