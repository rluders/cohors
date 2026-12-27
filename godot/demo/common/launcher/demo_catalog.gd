class_name DemoCatalog
extends RefCounted
## Discovers the demo feature scenes shown by the launcher (M0-11): one `demo_entry.tres` per
## `demo/<feature>/` folder, no shared list. Filters them for the launcher's cards (#489).

const ROOT := "res://demo/"
const ENTRY_FILE := "demo_entry.tres"
## The variant filter of the launcher: every demo, or only those with a 2D or a 3D scene.
const VARIANT_ALL := 0
const VARIANT_2D := 2
const VARIANT_3D := 3
## The categories in chip and card order, with their label and placeholder colour. An entry with
## another category sorts after these, labelled from its name.
const CATEGORIES := {
	&"basics": ["Basics", Color("#5c6b7a")],
	&"navigation": ["Navigation", Color("#2f7d6d")],
	&"movement": ["Movement", Color("#3c6fb0")],
	&"presentation": ["Presentation", Color("#7a5cb0")],
	&"simulation": ["Simulation", Color("#b0663c")],
	&"combat": ["Combat", Color("#b03c4a")],
	&"vision": ["Vision", Color("#3c9cb0")],
	&"economy": ["Economy", Color("#a68a2e")],
	&"gameplay": ["Gameplay", Color("#4f8a3c")],
	&"map_authoring": ["Map authoring", Color("#6b7a3c")],
}
const _OTHER_COLOR := Color("#56606b")


## Every `<root><folder>/demo_entry.tres`, sorted by order, then title.
## ResourceLoader.list_directory and ResourceLoader.exists also see exported (remapped) resources.
static func discover(root := ROOT) -> Array[DemoEntry]:
	var entries: Array[DemoEntry] = []
	for name in ResourceLoader.list_directory(root):
		if not name.ends_with("/"):
			continue
		var path := root.path_join(name).path_join(ENTRY_FILE)
		if not ResourceLoader.exists(path):
			continue
		var entry := load(path) as DemoEntry
		if entry == null:
			push_error("DemoCatalog: %s is not a DemoEntry" % path)
			continue
		entries.append(entry)
	entries.sort_custom(_before)
	return entries


## Every scene path of the entries, 2D before 3D, in entry order.
static func all_scenes(entries: Array[DemoEntry]) -> PackedStringArray:
	var result: PackedStringArray = []
	for entry in entries:
		result.append_array(entry.scenes())
	return result


## The entries grouped by category (CATEGORIES order, then other categories by name), each group
## keeping the order of `entries`.
static func grouped(entries: Array[DemoEntry]) -> Array[DemoEntry]:
	var keys := categories(entries)
	var result: Array[DemoEntry] = []
	for key in keys:
		for entry in entries:
			if entry.category == key:
				result.append(entry)
	return result


## The categories `entries` use, in chip order.
static func categories(entries: Array[DemoEntry]) -> Array[StringName]:
	var known: Array[StringName] = []
	var other: Array[StringName] = []
	for entry in entries:
		var list := known if CATEGORIES.has(entry.category) else other
		if not list.has(entry.category):
			list.append(entry.category)
	known.sort_custom(func(a: StringName, b: StringName) -> bool: return CATEGORIES.keys().find(a) < CATEGORIES.keys().find(b))
	other.sort_custom(func(a: StringName, b: StringName) -> bool: return String(a).naturalnocasecmp_to(b) < 0)
	known.append_array(other)
	return known


## The entries with the `variant` (VARIANT_*), in `category` (every one when empty), matching `query`.
static func filter(entries: Array[DemoEntry], variant: int, query: String, category: StringName) -> Array[DemoEntry]:
	var result: Array[DemoEntry] = []
	for entry in entries:
		if (variant == VARIANT_ALL or entry.has_variant(variant)) \
				and (category.is_empty() or entry.category == category) and entry.matches(query):
			result.append(entry)
	return result


static func category_label(category: StringName) -> String:
	if CATEGORIES.has(category):
		return CATEGORIES[category][0]
	return "Other" if category.is_empty() else String(category).capitalize()


static func category_color(category: StringName) -> Color:
	return CATEGORIES[category][1] if CATEGORIES.has(category) else _OTHER_COLOR


## How many pages `count` cards fill at `page_size` per page; at least one, an empty page.
static func page_count(count: int, page_size: int) -> int:
	return maxi(1, ceili(float(count) / maxi(1, page_size)))


static func _before(a: DemoEntry, b: DemoEntry) -> bool:
	if a.order != b.order:
		return a.order < b.order
	return a.title.naturalnocasecmp_to(b.title) < 0
