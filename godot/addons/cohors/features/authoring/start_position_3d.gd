@tool
@icon("res://addons/cohors/icons/start_position.svg")
class_name StartPosition3D
extends Marker3D
## Where player slot `slot` starts on a 3D map (#404). Its (x, z) position is the start on the grid
## plane and its forward axis (-Z, like a unit) the facing. MapDefinition.read_markers() copies every
## start marker of a map scene into the definition's slots; validation checks that the scene's markers
## number the slots 0..n-1. A plain marker: nothing runs at play time.

## Player slot index, from 0. Each slot has exactly one start marker.
@export_range(0, 15, 1, "or_greater") var slot := 0:
	set(value):
		slot = value
		update_configuration_warnings()


func _get_configuration_warnings() -> PackedStringArray:
	return PackedStringArray(["slot must not be negative"]) if slot < 0 else PackedStringArray()
