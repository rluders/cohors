class_name DemoEntry
extends Resource
## One row of the demo launcher (M0-11): a technical feature scene with its 2D and 3D variants.
## A task that adds a feature demo appends one DemoEntry to demo_catalog.tres.

@export var title := ""
@export_multiline var description := ""
@export_file("*.tscn") var scene_2d := ""
@export_file("*.tscn") var scene_3d := ""


func scenes() -> PackedStringArray:
	var result: PackedStringArray = []
	for path in [scene_2d, scene_3d]:
		if not path.is_empty():
			result.append(path)
	return result
