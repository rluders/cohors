@tool
@icon("res://addons/cohors/icons/map_definition.svg")
class_name MapDefinition
extends Resource
## A playable map (#404): its name, size and preview, its player slots (start, facing, starting units
## and resources), team presets, resource nodes, and the navigation grids it is checked against. The
## skirmish setup and the match loader (#402) read it; the map list shows `display_name` and `preview`.
##
## Placing: put StartPosition2D/3D and ResourceSpawn2D/3D markers in the map scene and press "Read
## markers from scene" (or call read_markers()). The markers set the starts, facings and resource nodes;
## the slots' starting units and resources stay as edited here.
##
## Validation (get_warnings(), reported by CohorsValidation in the inspector and validate_project.gd):
## - the definition: display_name and size set, team presets with one team per slot, starting unit ids
##   in `catalog` with counts of at least 1, amounts not negative, resource spawns with a type;
## - the scene, when `scene` is set: its StartPosition2D/3D markers number the slots 0..n-1 (read from
##   the scene's saved state, so the scene is loaded but never instantiated);
## - the ground grid (navigation_grids[&"ground"], required): no start is off the grid or on a blocked
##   cell, every start reaches every other start, and every start reaches its nearest spawn of each
##   resource type; no resource spawn is off the grid;
## - every other domain grid (#346): the starts that stand on a walkable cell of that domain reach each
##   other there. A start off the domain (a land start on a water grid) is not checked in it.
## Reachability is 4-connected over walkable cells, which is what NO_CORNER_CUTTING and NEVER paths
## can cross. The grid checks need the .NET build (NavigationGridResource); without it they are skipped
## and can_check_grids() is false.
##
## Preview: "Bake preview" renders the ground grid (MapPreview) with the starts and resource spawns into
## `preview`; bake_minimap_texture() renders the ground and blockers only, for Minimap.background_texture.

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"

@export_tool_button("Read markers from scene", "Load") var read_markers_action := _read_markers_from_inspector
@export_tool_button("Bake preview", "ImageTexture") var bake_preview_action := _bake_preview_from_inspector

## The name in the map list.
@export var display_name := ""
@export_multiline var description := ""
## The map scene; optional. When set, validation checks its start markers against `slots`.
@export_file("*.tscn", "*.scn") var scene := ""
## The playable area on the grid plane, in world units (metres in 3D, pixels in 2D).
@export var size := Vector2(64, 64)
## The picture in the map list; "Bake preview" renders one from the ground grid.
@export var preview: Texture2D
## Optional: the catalog that the slots' starting unit ids name.
@export var catalog: Catalog
## Movement domain id (MovementDomain.id) to its NavigationGridResource. &"ground" is required.
@export var navigation_grids: Dictionary[StringName, Resource] = {}
## The player slots; a slot's index is its number.
@export var slots: Array[MapPlayerSlot] = []
## Preset name to the team of each slot, e.g. {"1v1": [0, 1], "2v2": [0, 0, 1, 1]}.
@export var team_presets: Dictionary[String, PackedInt32Array] = {}
## The resource nodes of the map.
@export var resource_spawns: Array[MapResourceSpawn] = []


## Every problem of the map, in a fixed order. Empty when it is valid.
func get_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if display_name.strip_edges().is_empty():
		warnings.append("display_name is empty")
	if size.x <= 0.0 or size.y <= 0.0:
		warnings.append("size must be greater than 0 (is %s)" % size)
	if slots.is_empty():
		warnings.append("the map has no player slots")
	warnings.append_array(_slot_warnings())
	warnings.append_array(_preset_warnings())
	warnings.append_array(_spawn_warnings())
	warnings.append_array(_scene_warnings())
	if can_check_grids():
		warnings.append_array(_grid_warnings())
	return warnings


func is_valid() -> bool:
	return get_warnings().is_empty()


## True when the navigation grids can be read (the .NET build is available).
static func can_check_grids() -> bool:
	if not ResourceLoader.exists(GRID_RESOURCE):
		return false
	var script := load(GRID_RESOURCE) as Script
	return script != null and script.can_instantiate()


## The grid of a domain, or null.
func get_grid(domain: StringName = MovementDomain.GROUND) -> Resource:
	return navigation_grids.get(domain)


## Copies the StartPosition2D/3D and ResourceSpawn2D/3D markers under `root` (root included) into
## `slots` and `resource_spawns`. Slots are resized to the highest marker slot + 1; a slot keeps its
## starting units and resources. Positions are relative to `root`, so `root` need not be in the tree.
## Returns the problems found (negative or duplicate slots); the definition is updated either way.
func read_markers(root: Node) -> PackedStringArray:
	var problems := PackedStringArray()
	var starts: Dictionary[int, Node] = {}
	var spawns: Array[MapResourceSpawn] = []
	for node in _descendants(root):
		if node is StartPosition2D or node is StartPosition3D:
			var slot: int = node.slot
			if slot < 0:
				problems.append("%s has a negative slot (%d)" % [root.get_path_to(node), slot])
			elif starts.has(slot):
				problems.append("slot %d has two start markers: %s and %s" % [slot, root.get_path_to(starts[slot]), root.get_path_to(node)])
			else:
				starts[slot] = node
		elif node is ResourceSpawn2D or node is ResourceSpawn3D:
			var spawn := MapResourceSpawn.make(_plane_position(node, root), node.resource_type, node.amount, node.radius)
			spawns.append(spawn)
	var count := 0
	for slot in starts:
		count = maxi(count, slot + 1)
	var updated: Array[MapPlayerSlot] = []
	for i in count:
		var slot_data: MapPlayerSlot = slots[i] if i < slots.size() and slots[i] != null else MapPlayerSlot.new()
		if starts.has(i):
			slot_data.start_position = _plane_position(starts[i], root)
			slot_data.facing = _plane_facing(starts[i], root)
		else:
			problems.append("slot %d has no start marker" % i)
		updated.append(slot_data)
	slots = updated
	resource_spawns = spawns
	emit_changed()
	return problems


## The ground grid with the starts and resource spawns, `pixels_per_cell` pixels per cell (MapPreview).
## Null without a readable ground grid.
func bake_preview_image(pixels_per_cell := 4) -> Image:
	return MapPreview.bake(self, pixels_per_cell, true)


## The ground and blockers of the ground grid as a texture for Minimap.background_texture, which
## stretches it over the map rectangle from (0, 0) to `size`. The image covers that rectangle, so a
## grid with another origin or extent lines up with the minimap's markers: the grid is drawn at its
## place, and the part of the map it does not cover is blocked. Null without a readable ground grid.
func bake_minimap_texture(pixels_per_cell := 2) -> ImageTexture:
	var image := MapPreview.bake_map_area(self, pixels_per_cell)
	return ImageTexture.create_from_image(image) if image != null else null


# --- Static checks ----------------------------------------------------------------------------

func _slot_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	for i in slots.size():
		var slot := slots[i]
		if slot == null:
			warnings.append("slot %d is empty" % i)
			continue
		for unit_id in slot.starting_units:
			var count: int = slot.starting_units[unit_id]
			if count < 1:
				warnings.append("slot %d starts with %d of '%s' (must be at least 1)" % [i, count, unit_id])
			if catalog != null and not catalog.has_entry(unit_id):
				warnings.append("slot %d starts with '%s', which is not in the catalog" % [i, unit_id])
		for resource_type in slot.starting_resources:
			var amount: int = slot.starting_resources[resource_type]
			if amount < 0:
				warnings.append("slot %d starts with %d %s (must not be negative)" % [i, amount, resource_type])
	return warnings


func _preset_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	for preset in team_presets:
		var teams: PackedInt32Array = team_presets[preset]
		if teams.size() != slots.size():
			warnings.append("team preset '%s' lists %d teams for %d slots" % [preset, teams.size(), slots.size()])
		for team in teams:
			if team < 0:
				warnings.append("team preset '%s' has a negative team (%d)" % [preset, team])
				break
	return warnings


func _spawn_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	for i in resource_spawns.size():
		var spawn := resource_spawns[i]
		if spawn == null:
			warnings.append("resource spawn %d is empty" % i)
		elif spawn.resource_type.is_empty():
			warnings.append("resource spawn %d has no resource_type" % i)
	return warnings


## The scene's StartPosition2D/3D markers must number the slots 0..n-1. Read from the saved scene
## state without instantiating it, following instanced sub-scenes and the base of an inherited scene,
## so it finds the same markers as read_markers() on the instantiated scene.
func _scene_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if scene.is_empty():
		return warnings
	var packed := load(scene) as PackedScene if ResourceLoader.exists(scene) else null
	if packed == null:
		warnings.append("scene %s cannot be loaded" % scene)
		return warnings
	var nodes: Dictionary[String, Dictionary] = {}
	_collect_markers(packed.get_state(), ".", nodes, 0)
	var marked: Dictionary[int, int] = {}
	for path in nodes:
		var entry := nodes[path]
		if entry["start"]:
			marked[entry["slot"]] = marked.get(entry["slot"], 0) + 1
	for slot in marked:
		if marked[slot] > 1:
			warnings.append("scene has %d start markers for slot %d" % [marked[slot], slot])
		if slot < 0 or slot >= slots.size():
			warnings.append("scene has a start marker for slot %d, but the map has %d slots" % [slot, slots.size()])
	for i in slots.size():
		if not marked.has(i):
			warnings.append("scene has no start marker for slot %d" % i)
	return warnings



## Fills `nodes` (node path in the instantiated scene -> {"start": bool, "slot": int}) from `state`,
## mounted at `prefix`: first its base scene (an inherited scene), then each node, an instanced
## sub-scene first and then the properties this state sets on it, so a later override wins.
static func _collect_markers(state: SceneState, prefix: String, nodes: Dictionary[String, Dictionary], depth: int) -> void:
	if state == null or depth > 32:
		return
	_collect_markers(state.get_base_scene_state(), prefix, nodes, depth + 1)
	for node in state.get_node_count():
		var relative := String(state.get_node_path(node))
		if relative.begins_with("./"):
			relative = relative.substr(2)  # "./S1" and "S1" are the same node: one key per node
		var path := prefix if relative == "." else (relative if prefix == "." else prefix + "/" + relative)
		var instance := state.get_node_instance(node)
		if instance != null:
			_collect_markers(instance.get_state(), path, nodes, depth + 1)
		var entry: Dictionary = nodes.get(path, {"start": false, "slot": 0})
		for property in state.get_node_property_count(node):
			var property_name := state.get_node_property_name(node, property)
			var value: Variant = state.get_node_property_value(node, property)
			if property_name == &"script":
				entry["start"] = _is_start_script(value)
			elif property_name == &"slot" and value is int:
				entry["slot"] = value
		nodes[path] = entry

## Whether `value` is StartPosition2D/3D or a script that extends one, as `is` sees it in read_markers().
static func _is_start_script(value: Variant) -> bool:
	var script := value as Script
	var depth := 0
	while script != null and depth < 32:
		if script == StartPosition2D or script == StartPosition3D:
			return true
		script = script.get_base_script()
		depth += 1
	return false

# --- Grid checks ------------------------------------------------------------------------------

func _grid_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if not navigation_grids.has(MovementDomain.GROUND):
		warnings.append("the map has no ground navigation grid (navigation_grids[&\"ground\"])")
	var domains: Array[StringName] = navigation_grids.keys()
	domains.sort_custom(func(a: StringName, b: StringName) -> bool:
		return a == MovementDomain.GROUND or (b != MovementDomain.GROUND and String(a) < String(b)))
	for domain in domains:
		var grid := MapGridView.from_grid(navigation_grids[domain])
		if grid == null:
			warnings.append("the %s grid is not a baked NavigationGridResource" % domain)
			continue
		if domain == MovementDomain.GROUND:
			warnings.append_array(_ground_warnings(grid))
		else:
			warnings.append_array(_domain_warnings(grid, domain))
	return warnings


func _ground_warnings(grid: MapGridView) -> PackedStringArray:
	var warnings := PackedStringArray()
	var labels := grid.labels()
	var start_labels: Dictionary[int, int] = {}
	for i in slots.size():
		if slots[i] == null:
			continue
		var at := slots[i].start_position
		var cell := grid.cell_of(at)
		if not grid.has_cell(cell):
			warnings.append("slot %d start %s is off the ground grid" % [i, at])
		elif grid.is_blocked(cell):
			warnings.append("slot %d start %s is on a blocked cell %s of the ground grid" % [i, at, cell])
		else:
			start_labels[i] = labels[grid.index(cell)]
	warnings.append_array(_pair_warnings(start_labels, MovementDomain.GROUND))
	for i in resource_spawns.size():
		var spawn := resource_spawns[i]
		if spawn != null and not grid.has_cell(grid.cell_of(spawn.position)):
			warnings.append("resource spawn %d (%s) at %s is off the ground grid" % [i, spawn.resource_type, spawn.position])
	for slot in start_labels:
		for spawn_index in _nearest_spawns(slots[slot].start_position, grid):
			var spawn := resource_spawns[spawn_index]
			if not grid.reaches(labels, start_labels[slot], spawn.position, spawn.radius):
				warnings.append("slot %d cannot reach its nearest %s (resource spawn %d at %s) on the ground grid" % [slot, spawn.resource_type, spawn_index, spawn.position])
	return warnings


func _domain_warnings(grid: MapGridView, domain: StringName) -> PackedStringArray:
	var labels := grid.labels()
	var start_labels: Dictionary[int, int] = {}
	for i in slots.size():
		if slots[i] == null:
			continue
		var cell := grid.cell_of(slots[i].start_position)
		if grid.has_cell(cell) and not grid.is_blocked(cell):
			start_labels[i] = labels[grid.index(cell)]
	return _pair_warnings(start_labels, domain)


## "slot a cannot reach slot b" for every pair of starts in different walkable areas, a < b.
func _pair_warnings(start_labels: Dictionary[int, int], domain: StringName) -> PackedStringArray:
	var warnings := PackedStringArray()
	var reached: Array[int] = start_labels.keys()
	reached.sort()
	for a in reached.size():
		for b in range(a + 1, reached.size()):
			if start_labels[reached[a]] != start_labels[reached[b]]:
				warnings.append("slot %d cannot reach slot %d on the %s grid" % [reached[a], reached[b], domain])
	return warnings


## Per resource type, the index of the spawn on the grid nearest to `from` (straight line; the first on
## a tie), in type order.
func _nearest_spawns(from: Vector2, grid: MapGridView) -> Array[int]:
	var best: Dictionary[String, int] = {}
	for i in resource_spawns.size():
		var spawn := resource_spawns[i]
		if spawn == null or spawn.resource_type.is_empty() or not grid.has_cell(grid.cell_of(spawn.position)):
			continue
		var current: int = best.get(spawn.resource_type, -1)
		if current == -1 or from.distance_squared_to(spawn.position) < from.distance_squared_to(resource_spawns[current].position):
			best[spawn.resource_type] = i
	var types: Array[String] = best.keys()
	types.sort()
	var nearest: Array[int] = []
	for type in types:
		nearest.append(best[type])
	return nearest


# --- Markers ----------------------------------------------------------------------------------

static func _descendants(root: Node) -> Array[Node]:
	var nodes: Array[Node] = [root]
	var i := 0
	while i < nodes.size():
		nodes.append_array(nodes[i].get_children())
		i += 1
	return nodes


## A marker's position on the grid plane relative to `root`'s parent: (x, y) in 2D, (x, z) in 3D.
static func _plane_position(node: Node, root: Node) -> Vector2:
	if node is Node3D:
		var origin := _transform_3d(node, root).origin
		return Vector2(origin.x, origin.z)
	return _transform_2d(node, root).origin


static func _plane_facing(node: Node, root: Node) -> float:
	if node is Node3D:
		var forward := -_transform_3d(node, root).basis.z
		return Vector2(forward.x, forward.z).angle() if Vector2(forward.x, forward.z).length_squared() > 0.0 else 0.0
	return _transform_2d(node, root).x.angle()


static func _transform_3d(node: Node, root: Node) -> Transform3D:
	var result := Transform3D.IDENTITY
	var current := node
	while current != null:
		if current is Node3D:
			result = (current as Node3D).transform * result
			# A top_level node ignores its ancestors' transforms, as Godot places it.
			if (current as Node3D).top_level:
				break
		if current == root:
			break
		current = current.get_parent()
	return result


static func _transform_2d(node: Node, root: Node) -> Transform2D:
	var result := Transform2D.IDENTITY
	var current := node
	while current != null:
		if current is Node2D:
			result = (current as Node2D).transform * result
			if (current as Node2D).top_level:
				break
		if current == root:
			break
		current = current.get_parent()
	return result


# --- Inspector actions ------------------------------------------------------------------------

func _read_markers_from_inspector() -> void:
	if scene.is_empty() or not ResourceLoader.exists(scene):
		push_error("MapDefinition: set `scene` to the map scene before reading its markers")
		return
	var packed := load(scene) as PackedScene
	var root := packed.instantiate() if packed != null else null
	if root == null:
		push_error("MapDefinition: %s cannot be instantiated" % scene)
		return
	var problems := read_markers(root)
	root.free()
	for problem in problems:
		push_warning("MapDefinition: %s" % problem)
	print("MapDefinition: read %d slots and %d resource spawns from %s" % [slots.size(), resource_spawns.size(), scene])


func _bake_preview_from_inspector() -> void:
	var image := bake_preview_image()
	if image == null:
		push_error("MapDefinition: the preview needs a baked ground grid (navigation_grids[&\"ground\"])")
		return
	preview = preview_texture(image)
	emit_changed()


## `image` as a lossless PortableCompressedTexture2D that keeps its data, so it saves inline in the
## definition's .tres.
static func preview_texture(image: Image) -> PortableCompressedTexture2D:
	var texture := PortableCompressedTexture2D.new()
	texture.keep_compressed_buffer = true
	texture.create_from_image(image, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS)
	return texture
