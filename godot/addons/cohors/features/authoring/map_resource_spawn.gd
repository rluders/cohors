@tool
@icon("res://addons/cohors/icons/resource_spawn.svg")
class_name MapResourceSpawn
extends Resource
## One resource node of a MapDefinition (#404), as placed with ResourceSpawn2D/3D.

## Its position on the grid plane: (x, y) in 2D, (x, z) in 3D.
@export var position := Vector2.ZERO
## The resource it gives, as in CatalogEntry.cost and the economy stocks, e.g. "gold".
@export var resource_type := ""
## How much it holds; 0 is unlimited or game-defined.
@export_range(0, 100000, 1, "or_greater") var amount := 0
## Footprint radius on the grid plane: a unit reaches the spawn from a walkable cell within radius plus
## one cell of its position.
@export_range(0.0, 64.0, 0.01, "or_greater") var radius := 0.0


static func make(at: Vector2, type: String, spawn_amount := 0, spawn_radius := 0.0) -> MapResourceSpawn:
	var spawn := MapResourceSpawn.new()
	spawn.position = at
	spawn.resource_type = type
	spawn.amount = spawn_amount
	spawn.radius = spawn_radius
	return spawn
