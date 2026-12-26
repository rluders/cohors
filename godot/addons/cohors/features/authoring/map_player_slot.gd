@tool
@icon("res://addons/cohors/icons/start_position.svg")
class_name MapPlayerSlot
extends Resource
## One player slot of a MapDefinition (#404): where the player starts and what it starts with. The
## slot's index in MapDefinition.slots is its number (StartPosition2D/3D.slot).

## The start on the grid plane: (x, y) in 2D, (x, z) in 3D. MapDefinition.read_markers() sets it.
@export var start_position := Vector2.ZERO
## The facing on the grid plane, in radians: 0 faces +x, PI / 2 faces +y (2D) or +z (3D).
@export_range(-180.0, 180.0, 0.1, "radians_as_degrees") var facing := 0.0
## Catalog entry id to count, e.g. {&"worker": 4, &"town_hall": 1}. Checked against
## MapDefinition.catalog when it is set.
@export var starting_units: Dictionary[StringName, int] = {}
## Resource type to amount, e.g. {"gold": 200}: the slot's team stock at the start.
@export var starting_resources: Dictionary[String, int] = {}


## The facing as a unit direction on the grid plane.
func facing_direction() -> Vector2:
	return Vector2.from_angle(facing)
