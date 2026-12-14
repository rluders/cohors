class_name DemoCatalog
extends Resource
## The list of demo feature scenes shown by the launcher (M0-11).

@export var entries: Array[DemoEntry] = []


## Every scene path in the catalog, 2D before 3D, in entry order.
func all_scenes() -> PackedStringArray:
	var result: PackedStringArray = []
	for entry in entries:
		result.append_array(entry.scenes())
	return result
