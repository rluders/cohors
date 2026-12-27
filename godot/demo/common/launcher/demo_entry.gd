class_name DemoEntry
extends Resource
## One card of the demo launcher (M0-11, #489): a technical feature scene with its 2D and 3D variants.
## Each demo folder holds its own entry as `demo/<feature>/demo_entry.tres`; the launcher discovers
## it (DemoCatalog.discover), so adding a demo touches only files inside its own folder.
## Every field but a scene is optional: a demo with no `thumbnail` gets a generated placeholder.

@export var title := ""
## The one-line text on the card.
@export var summary := ""
## The full text of the details panel.
@export_multiline var description := ""
## The filter chip and sorting group: one of DemoCatalog.CATEGORIES (another one gets its own chip).
@export var category: StringName = &""
## Extra words the launcher search matches, besides the title and the summary.
@export var tags: PackedStringArray = []
## The card and details image, about 480 x 270 (tools/demo/capture-thumbnails.sh).
@export var thumbnail: Texture2D
## The "what to try" list of the details panel: controls and things to look for, one per line.
@export_multiline var controls := ""
## Launcher position: entries sort by order, then title. Existing demos use steps of 10.
@export var order := 0
@export_file("*.tscn") var scene_2d := ""
@export_file("*.tscn") var scene_3d := ""


func scenes() -> PackedStringArray:
	var result: PackedStringArray = []
	for path in [scene_2d, scene_3d]:
		if not path.is_empty():
			result.append(path)
	return result


## The scene of `dimension` (2 or 3), or "" when the demo has no such variant.
func scene_for(dimension: int) -> String:
	match dimension:
		2:
			return scene_2d
		3:
			return scene_3d
	return ""


func has_variant(dimension: int) -> bool:
	return not scene_for(dimension).is_empty()


## Whether every word of `query` is found, without case, in the title, the summary or a tag.
func matches(query: String) -> bool:
	var haystack := " ".join([title, summary, " ".join(tags)]).to_lower()
	for word in query.to_lower().split(" ", false):
		if not haystack.contains(word):
			return false
	return true
