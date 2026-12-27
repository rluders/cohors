@tool
extends RefCounted
## Scene templates (#396): an RTS map, a unit, a building and a resource node, in 2D and 3D. write() builds
## the template from its parameters and saves ordinary Godot content into a folder: a .tscn per scene and
## a .tres per shared resource (event channels, navigation grid, movement profile). Nothing generated
## stays hidden: the scenes use the addon's node types and its shipped prefabs (camera rig, selection box,
## selection ring, fog of war, minimap) like a hand-made scene, and the user owns and edits the result.
## The Cohors > New... menu (scene_templates_editor_module.gd) calls write() from its dialog.
##
## Every map is laid out the same way: the ground spans (0, 0) to the map size on the ground plane ((x, z)
## in 3D, (x, y) in 2D), which is where the fog of war and the minimap expect it, and the navigation grid
## covers it with one cell per CELL_3D metre or CELL_2D pixels. The map's placeholder unit is a unit
## template scene of its own (`<name>_unit.tscn`), instanced in `Entities`. `StartPositions` holds two
## player starts (StartPosition2D/3D, slots 0 and 1) at a quarter and three quarters of the diagonal, each
## facing the centre, for a MapDefinition's "Read markers from scene" (#404).
##
## Physics layers: entities (units, buildings, resource nodes) are on layer 2 and the ground on layer 4, in
## the group "surface". The default PickingProfile selects on layers 1 and 2 and commands on all of them,
## so a click picks an entity and a right click on the ground is a move.

const PROJECTILE_DATA_SCRIPT := "res://addons/cohors/features/combat/projectile_data.gd"
const MAP := &"map"
const UNIT := &"unit"
const BUILDING := &"building"
const RESOURCE_NODE := &"resource_node"
const KINDS: Array[StringName] = [MAP, UNIT, BUILDING, RESOURCE_NODE]
const MELEE := &"melee"
const RANGED := &"ranged"

## Metres per navigation cell in 3D, and pixels per cell in 2D.
const CELL_3D := 1.0
const CELL_2D := 32.0
## Vision cell side in 2D (VisionManager allows at most 16 world units).
const VISION_CELL_2D := 16.0
## Collision layer bit values: layer 2 for entities, layer 4 for the ground.
const ENTITY_LAYER := 2
const GROUND_LAYER := 8
const SURFACE_GROUP := &"surface"
const TEAM_COLORS: Array[Color] = [Color(0.0, 0.61, 0.92), Color(0.92, 0.35, 0.1), Color(0.3, 0.75, 0.3), Color(0.85, 0.75, 0.2)]

## Parameters and their defaults. `speed` 0 means the dimension's default (DEFAULT_SPEED_3D or _2D).
const DEFAULTS := {
	"name": "",
	"folder": "res://",
	"dimension": 3,
	"team": 0,
	"map_width": 64,
	"map_height": 64,
	"attack": MELEE,
	"speed": 0.0,
	"health": 100,
}
const DEFAULT_SPEED_3D := 5.0
const DEFAULT_SPEED_2D := 160.0
const MIN_MAP_CELLS := 8
const MAX_MAP_CELLS := 1024

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const GRID_BACKEND := "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"
const ENTITY_REGISTRY := "res://addons/cohors/core/entity_registry.gd"
const MOVEMENT_SYSTEM := "res://addons/cohors/features/movement/movement_system.gd"
const RTS_CONTROLLER := "res://addons/cohors/core/rts_controller.gd"
const SELECTION_MANAGER := "res://addons/cohors/features/selection/selection_manager.gd"
const COMMAND_MANAGER := "res://addons/cohors/features/command/command_manager.gd"
const VISION_MANAGER := "res://addons/cohors/features/vision/vision_manager.gd"
const CAMERA_2D := "res://addons/cohors/features/camera/camera_controller_2d.gd"
const SELECTABLE := "res://addons/cohors/features/selection/selectable_component.gd"
const DAMAGEABLE := "res://addons/cohors/features/combat/damageable_component.gd"
const MELEE_ATTACK := "res://addons/cohors/features/combat/melee_attack_component.gd"
const PROJECTILE_ATTACK := "res://addons/cohors/features/combat/projectile_attack_component.gd"
const COLLECTABLE := "res://addons/cohors/features/resource/collectable_component.gd"
const UNIT_3D := "res://addons/cohors/entities/unit_entity.gd"
const UNIT_2D := "res://addons/cohors/entities/unit_entity_2d.gd"
const BUILDING_3D := "res://addons/cohors/entities/building_entity.gd"
const BUILDING_2D := "res://addons/cohors/entities/building_entity_2d.gd"
const START_POSITION_2D := "res://addons/cohors/features/authoring/start_position_2d.gd"
const START_POSITION_3D := "res://addons/cohors/features/authoring/start_position_3d.gd"
const RESOURCE_3D := "res://addons/cohors/entities/resource_entity.gd"
const RESOURCE_2D := "res://addons/cohors/entities/resource_entity_2d.gd"
const CAMERA_RIG_SCENE := "res://addons/cohors/features/camera/camera_controller.tscn"
const SELECTION_BOX_SCENE := "res://addons/cohors/features/selection/selection_box.tscn"
const SELECTION_RING_SCENE := "res://addons/cohors/features/selection/selection_ring.tscn"
const FOG_SCENE := "res://addons/cohors/features/vision/fog_of_war.tscn"
const MINIMAP_SCENE := "res://addons/cohors/features/vision/minimap.tscn"


## The InputMap actions a map's managers and camera read, and their default mouse button. A new project has
## none of them; the editor module adds the missing ones to the project settings when it writes a map.
const INPUT_ACTIONS := {
	"select": MOUSE_BUTTON_LEFT,
	"command": MOUSE_BUTTON_RIGHT,
	"zoom_in": MOUSE_BUTTON_WHEEL_UP,
	"zoom_out": MOUSE_BUTTON_WHEEL_DOWN,
	"camera_rotate": MOUSE_BUTTON_MIDDLE,
}


## The INPUT_ACTIONS the project settings (`store`: ProjectSettings, or a test fake) do not define yet.
static func missing_input_actions(store: Object = ProjectSettings) -> PackedStringArray:
	var missing := PackedStringArray()
	for action: String in INPUT_ACTIONS:
		if not store.has_setting("input/" + action):
			missing.append(action)
	return missing


## The project setting value ("input/<action>") of INPUT_ACTIONS[action]: its mouse button.
static func input_action_setting(action: String) -> Dictionary:
	var click := InputEventMouseButton.new()
	click.button_index = INPUT_ACTIONS[action]
	click.pressed = true
	return {"deadzone": 0.5, "events": [click]}


## `params` over DEFAULTS, with `speed` resolved for the dimension.
static func resolve(params: Dictionary) -> Dictionary:
	var resolved := DEFAULTS.duplicate()
	resolved.merge(params, true)
	resolved["attack"] = StringName(resolved["attack"])
	if float(resolved["speed"]) <= 0.0:
		resolved["speed"] = DEFAULT_SPEED_2D if int(resolved["dimension"]) == 2 else DEFAULT_SPEED_3D
	return resolved


## The problem with `params` for template `kind` ("" when they are valid). Existing files are not checked.
static func validate(kind: StringName, params: Dictionary) -> String:
	var p := resolve(params)
	if not kind in KINDS:
		return "Unknown template '%s'." % kind
	if file_base(p["name"]).is_empty():
		return "Enter a name made of letters, digits and spaces."
	if not String(p["folder"]).begins_with("res://") and not String(p["folder"]).begins_with("user://"):
		return "The folder must be a res:// (or user://) path."
	if not int(p["dimension"]) in [2, 3]:
		return "The dimension must be 2 or 3."
	if int(p["team"]) < 0:
		return "The team cannot be negative."
	if kind == MAP:
		for key: String in ["map_width", "map_height"]:
			if int(p[key]) < MIN_MAP_CELLS or int(p[key]) > MAX_MAP_CELLS:
				return "The map size must be %d to %d cells." % [MIN_MAP_CELLS, MAX_MAP_CELLS]
	if kind == UNIT:
		if not p["attack"] in [MELEE, RANGED]:
			return "The attack must be melee or ranged."
		if int(p["health"]) <= 0:
			return "The health must be positive."
	return ""


## The file name stem for `name`: "Forest Map" -> "forest_map". Empty when nothing usable is left.
static func file_base(name: String) -> String:
	var cleaned := ""
	for c in name.strip_edges():
		cleaned += c if (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") else " "
	var words := PackedStringArray()
	for word in cleaned.split(" ", false):
		words.append(word.to_snake_case())
	return "_".join(words)


## The files write() creates for `kind` and `params`, the scene first.
static func planned_files(kind: StringName, params: Dictionary) -> PackedStringArray:
	var p := resolve(params)
	var stem := String(p["folder"]).path_join(file_base(p["name"]))
	match kind:
		MAP:
			return PackedStringArray([stem + ".tscn", stem + "_selection_events.tres", stem + "_order_events.tres",
				stem + "_navigation_grid.tres", stem + "_unit.tscn", stem + "_unit_movement.tres"])
		UNIT:
			return PackedStringArray([stem + ".tscn", stem + "_movement.tres"])
	return PackedStringArray([stem + ".tscn"])


## Builds template `kind` from `params` (see DEFAULTS) and saves it under params.folder. Refuses to replace
## an existing file. When a save fails, removes the files this call already wrote, so a failed template
## leaves nothing behind. Returns {"error": "" or the problem, "scene": the main scene's path, "files":
## every file written and left on disk (on failure, only those that could not be removed)}.
static func write(kind: StringName, params: Dictionary) -> Dictionary:
	var result := {"error": "", "scene": "", "files": PackedStringArray()}
	var written := []
	var problem := validate(kind, params)
	if not problem.is_empty():
		result["error"] = problem
		return result
	var p := resolve(params)
	var files := planned_files(kind, p)
	for path in files:
		if FileAccess.file_exists(path):
			result["error"] = "%s already exists." % path
			return result
	var folder_error := DirAccess.make_dir_recursive_absolute(String(p["folder"]))
	if folder_error != OK:
		result["error"] = "Cannot create %s (%s)." % [p["folder"], error_string(folder_error)]
		return result
	match kind:
		MAP:
			problem = _write_map(p, files, written)
		UNIT:
			problem = _write_unit(p, files[0], files[1], written)
		BUILDING:
			problem = _save_scene(build_building(p), files[0], written)
		RESOURCE_NODE:
			problem = _save_scene(build_resource_node(p), files[0], written)
	if not problem.is_empty():
		problem += _remove_written(written)
	result["error"] = problem
	result["files"] = PackedStringArray(written)
	result["scene"] = files[0] if problem.is_empty() else ""
	return result


# --- Map ---------------------------------------------------------------------------------------------

## The RTS map for `params`: world, ground, navigation, movement, selection, commands, vision, minimap,
## camera, and `placeholder_unit` (a unit scene) instanced at the centre. `selection_events`,
## `order_events` and `grid` are the resources it wires (EventChannel, EventChannel, NavigationGridResource).
static func build_map(params: Dictionary, selection_events: EventChannel, order_events: EventChannel,
		grid: Resource, placeholder_unit: PackedScene) -> Node:
	var p := resolve(params)
	var is_2d := int(p["dimension"]) == 2
	var cell := CELL_2D if is_2d else CELL_3D
	var size := Vector2(int(p["map_width"]), int(p["map_height"])) * cell
	var center := size * 0.5
	var team := int(p["team"])
	var root: Node = Node2D.new() if is_2d else Node3D.new()
	root.name = node_name(p["name"])

	var ground: Node
	if is_2d:
		ground = _build_ground_2d(root, size)
	else:
		_build_lighting(root)
		ground = _build_ground_3d(root, size)

	_add(root, _scripted(Node.new(), ENTITY_REGISTRY, "EntityRegistry"))
	var backend := _scripted(Node.new(), GRID_BACKEND, "NavigationBackend")
	backend.set("Grid", grid)
	_add(root, backend)
	var movement := _scripted(Node.new(), MOVEMENT_SYSTEM, "MovementSystem")
	movement.set("navigation_backend", backend)
	var navigation_profile := NavigationProfile.new()
	navigation_profile.dimension = 2 if is_2d else 3
	navigation_profile.cell_size = cell
	movement.set("navigation_profile", navigation_profile)
	_add(root, movement)

	var entities: Node = Node2D.new() if is_2d else Node3D.new()
	entities.name = "Entities"
	_add(root, entities)
	if placeholder_unit != null:
		var unit := placeholder_unit.instantiate()
		unit.name = "PlaceholderUnit"
		unit.set("position", center if is_2d else Vector3(center.x, 0.0, center.y))
		_add(entities, unit)
	_build_start_positions(root, is_2d, size)

	var camera := _build_camera(root, is_2d, size)
	var hud := CanvasLayer.new()
	hud.name = "HUD"
	var selection_box: Node = load(SELECTION_BOX_SCENE).instantiate()
	selection_box.name = "SelectionBox"

	var controller := _scripted(Node.new(), RTS_CONTROLLER, "RTSController")
	_add(root, controller)
	var selection := _scripted(Node.new(), SELECTION_MANAGER, "SelectionManager")
	selection.set("team", team)
	selection.set("selection_events", selection_events)
	selection.set("camera", camera)
	selection.set("selection_box", selection_box)
	_add(controller, selection)
	var commands := _scripted(Node.new(), COMMAND_MANAGER, "CommandManager")
	commands.set("team", team)
	commands.set("selection_events", selection_events)
	commands.set("order_events", order_events)
	commands.set("map_bounds", Rect2(Vector2.ZERO, size))
	_add(controller, commands)
	var vision := _scripted(Node.new(), VISION_MANAGER, "VisionManager")
	vision.set("observing_team", team)
	vision.set("team_count", maxi(2, team + 1))
	if is_2d:
		vision.set("grid_cell_size", VISION_CELL_2D)
		vision.set("fog_size", Vector2i(size))
	else:
		vision.set("map_mesh_node", ground.get_node("Mesh"))
		vision.set("fog_size", Vector2i(size))
	_add(controller, vision)
	controller.set("team", team)
	controller.set("selection_manager", selection)
	controller.set("command_manager", commands)
	controller.set("selection_events", selection_events)
	controller.set("order_events", order_events)

	if not is_2d:
		var fog: Node = load(FOG_SCENE).instantiate()
		fog.name = "FogOfWar"
		fog.set("vision_manager", vision)
		# Setting the manager binds its fog texture; that texture is made at run time, not scene content.
		var fog_material := fog.get("material_override") as ShaderMaterial
		if fog_material != null:
			fog_material.set_shader_parameter("world_visibility_texture", null)
		_add(root, fog)

	_add(root, hud)
	_add(hud, selection_box)
	var panel := PanelContainer.new()
	panel.name = "MinimapPanel"
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	panel.custom_minimum_size = Vector2(220, 220)
	panel.offset_left = -232.0
	panel.offset_top = 12.0
	panel.offset_right = -12.0
	panel.offset_bottom = 232.0
	_add(hud, panel)
	var minimap: Control = load(MINIMAP_SCENE).instantiate()
	minimap.name = "Minimap"
	minimap.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	minimap.set("vision_manager", vision)
	minimap.set("selection_manager", selection)
	minimap.set("camera", camera)
	minimap.set("background_color", Color(0.2, 0.32, 0.2))
	_add(panel, minimap)
	return root


## Two start markers, slots 0 and 1, at 1/4 and 3/4 of the map's diagonal, each facing the centre.
static func _build_start_positions(root: Node, is_2d: bool, size: Vector2) -> void:
	var starts: Node = Node2D.new() if is_2d else Node3D.new()
	starts.name = "StartPositions"
	_add(root, starts)
	for slot in 2:
		var at := size * (0.25 if slot == 0 else 0.75)
		var toward := size * 0.5 - at
		var marker := _scripted(Marker2D.new() if is_2d else Marker3D.new(), START_POSITION_2D if is_2d else START_POSITION_3D, "Start%d" % slot)
		marker.set("slot", slot)
		if is_2d:
			marker.set("position", at)
			marker.set("rotation", toward.angle())
		else:
			marker.set("position", Vector3(at.x, 0.0, at.y))
			# A Node3D faces -Z; turning by y = atan2(-x, -z) faces it along (x, z).
			marker.set("rotation", Vector3(0.0, atan2(-toward.x, -toward.y), 0.0))
		_add(starts, marker)


## A NavigationGridResource of `width` x `height` open cells of `cell_size`, origin (0, 0); null and an
## error on failure (`error` gets the message).
static func build_grid(width: int, height: int, cell_size: float, error: Array = []) -> Resource:
	var grid: Resource = load(GRID_RESOURCE).new()
	var cost := PackedInt32Array()
	cost.resize(width * height)
	cost.fill(100)
	var elevation := PackedFloat32Array()
	elevation.resize(width * height)
	var blocked := PackedByteArray()
	blocked.resize(width * height)
	var message: String = grid.set_cells(width, height, cell_size, 32, Vector2.ZERO, cost, elevation, blocked)
	if not message.is_empty():
		error.append(message)
		return null
	return grid


static func _build_lighting(root: Node) -> void:
	var environment := WorldEnvironment.new()
	environment.name = "WorldEnvironment"
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.32, 0.4, 0.5)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color(0.6, 0.6, 0.65)
	_add(root, environment)
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-55.0, 35.0, 0.0)
	sun.shadow_enabled = true
	_add(root, sun)


static func _build_ground_3d(root: Node, size: Vector2) -> Node:
	var ground := StaticBody3D.new()
	ground.name = "Ground"
	ground.position = Vector3(size.x * 0.5, 0.0, size.y * 0.5)
	ground.collision_layer = GROUND_LAYER
	ground.collision_mask = 0
	_add(root, ground, true)
	var mesh := MeshInstance3D.new()
	mesh.name = "Mesh"
	var plane := PlaneMesh.new()
	plane.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.3, 0.45, 0.28)
	plane.material = material
	mesh.mesh = plane
	_add(ground, mesh)
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	var box := BoxShape3D.new()
	box.size = Vector3(size.x, 0.1, size.y)
	shape.shape = box
	shape.position = Vector3(0.0, -0.05, 0.0)
	_add(ground, shape)
	return ground


static func _build_ground_2d(root: Node, size: Vector2) -> Node:
	var ground := StaticBody2D.new()
	ground.name = "Ground"
	ground.collision_layer = GROUND_LAYER
	ground.collision_mask = 0
	_add(root, ground, true)
	var visual := Polygon2D.new()
	visual.name = "Placeholder"
	visual.polygon = PackedVector2Array([Vector2.ZERO, Vector2(size.x, 0.0), size, Vector2(0.0, size.y)])
	visual.color = Color(0.2, 0.3, 0.2)
	_add(ground, visual)
	var shape := CollisionShape2D.new()
	shape.name = "Shape"
	var rect := RectangleShape2D.new()
	rect.size = size
	shape.shape = rect
	shape.position = size * 0.5
	_add(ground, shape)
	return ground


## The camera: the addon's CameraController rig (3D), placed and bounded so its view centre stays over the
## ground and starts on the map centre, or a CameraController2D bounded to the ground (2D).
static func _build_camera(root: Node, is_2d: bool, size: Vector2) -> Node:
	if is_2d:
		var camera_2d := _scripted(Camera2D.new(), CAMERA_2D, "Camera")
		camera_2d.position = size * 0.5
		camera_2d.set("map_bounds", Rect2(Vector2.ZERO, size))
		_add(root, camera_2d)
		return camera_2d
	var rig: Node3D = load(CAMERA_RIG_SCENE).instantiate()
	rig.name = "CameraRig"
	var look := _rig_view_offset(rig)
	rig.position = Vector3(size.x * 0.5 - look.x, 0.0, size.y * 0.5 - look.y)
	rig.set("map_bounds", Rect2(-look, size))
	_add(root, rig)
	return rig


## Where the rig's camera looks on the ground (y = 0), relative to the rig, on (x, z).
static func _rig_view_offset(rig: Node3D) -> Vector2:
	var camera := rig.get_node_or_null(^"Camera3D") as Node3D
	if camera == null:
		return Vector2.ZERO
	var forward := -camera.transform.basis.z
	if absf(forward.y) < 0.0001:
		return Vector2(camera.position.x, camera.position.z)
	var hit := camera.position + forward * (-camera.position.y / forward.y)
	return Vector2(hit.x, hit.z)


# --- Unit, building, resource node ------------------------------------------------------------------

## A unit (UnitEntity in 3D, UnitEntity2D in 2D) of `params.team` with a selection ring, a
## SelectableComponent, a DamageableComponent of `params.health`, a melee or projectile AttackComponent
## and `movement_profile` (params.speed). The capsule or circle is a placeholder to replace.
static func build_unit(params: Dictionary, movement_profile: MovementProfile) -> Node:
	var p := resolve(params)
	var is_2d := int(p["dimension"]) == 2
	var root := _entity_root(p, UNIT_2D if is_2d else UNIT_3D, false)
	root.set("movement_profile", movement_profile)
	if is_2d:
		root.set("sight_range", int(8 * CELL_2D))
		root.set("target_radius", 12.0)
		_entity_body_2d(root, _circle(12.0))
		_placeholder_2d(root, _circle_points(12.0), _team_color(p))
	else:
		root.set("sight_range", 10)
		root.set("target_radius", 0.4)
		var capsule := CapsuleShape3D.new()
		capsule.radius = 0.4
		capsule.height = 1.8
		var mesh := CapsuleMesh.new()
		mesh.radius = 0.4
		mesh.height = 1.8
		_entity_body_3d(root, capsule, mesh, 0.9, _team_color(p))
	var ring := _selection_ring(root, is_2d, 1.0 if not is_2d else 16.0)
	var components := _components(root)
	_selectable(components, root, ring)
	_damageable(components, int(p["health"]))
	var ranged: bool = p["attack"] == RANGED
	var attack := _scripted(Node.new(), PROJECTILE_ATTACK if ranged else MELEE_ATTACK, "Attack")
	var scale := CELL_2D if is_2d else 1.0
	attack.set("attack_range", (8.0 if ranged else 1.5) * scale)
	if ranged:
		# Loaded at run time, not named: ProjectileData names a C# type, and the plugin must load on a clean
		# install before the assembly is built (#370).
		attack.set("projectile", load(PROJECTILE_DATA_SCRIPT).new())
	_add(components, attack)
	return root


## The unit's MovementProfile: `params.speed` and the profile defaults, scaled to pixels in 2D.
static func build_movement_profile(params: Dictionary) -> MovementProfile:
	var p := resolve(params)
	var profile := MovementProfile.new()
	if int(p["dimension"]) == 2:
		for key: String in ["max_acceleration", "arrival_radius", "arrival_tolerance", "waypoint_tolerance", "agent_radius",
				"separation_radius", "avoidance_lookahead", "rest_speed"]:
			profile.set(key, float(profile.get(key)) * CELL_2D)
		profile.agent_radius = 12.0
	profile.max_speed = float(p["speed"])
	return profile


## A building (BuildingEntity in 3D, BuildingEntity2D in 2D) of `params.team`: a box footprint, a selection
## ring, a SelectableComponent and a DamageableComponent. The box is a placeholder to replace.
static func build_building(params: Dictionary) -> Node:
	var p := resolve(params)
	var is_2d := int(p["dimension"]) == 2
	var root := _entity_root(p, BUILDING_2D if is_2d else BUILDING_3D, true)
	if is_2d:
		var half := 1.5 * CELL_2D
		root.set("target_size", Vector2(half, half) * 2.0)
		root.set("sight_range", int(6 * CELL_2D))
		var rect := RectangleShape2D.new()
		rect.size = Vector2(half, half) * 2.0
		_entity_body_2d(root, rect)
		_placeholder_2d(root, PackedVector2Array([Vector2(-half, -half), Vector2(half, -half), Vector2(half, half), Vector2(-half, half)]),
			_team_color(p))
	else:
		root.set("target_size", Vector2(4.0, 4.0))
		root.set("sight_range", 8)
		var box := BoxShape3D.new()
		box.size = Vector3(4.0, 3.0, 4.0)
		var mesh := BoxMesh.new()
		mesh.size = box.size
		_entity_body_3d(root, box, mesh, 1.5, _team_color(p))
	var ring := _selection_ring(root, is_2d, 3.2 if not is_2d else 56.0)
	var components := _components(root)
	_selectable(components, root, ring)
	_damageable(components, 500)
	return root


## A resource node (ResourceEntity in 3D, ResourceEntity2D in 2D) of `params.team` holding 1000 gold in a
## CollectableComponent, with a selection ring and a SelectableComponent. The cylinder or circle is a
## placeholder to replace.
static func build_resource_node(params: Dictionary) -> Node:
	var p := resolve(params)
	var is_2d := int(p["dimension"]) == 2
	var root := _entity_root(p, RESOURCE_2D if is_2d else RESOURCE_3D, true)
	root.set("resource_type", "gold")
	root.set("resource_amount", 1000)
	var gold := Color(0.95, 0.78, 0.2)
	if is_2d:
		root.set("target_radius", 24.0)
		_entity_body_2d(root, _circle(24.0))
		_placeholder_2d(root, _circle_points(24.0), gold)
	else:
		root.set("target_radius", 1.0)
		var cylinder := CylinderShape3D.new()
		cylinder.radius = 1.0
		cylinder.height = 1.5
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.6
		mesh.bottom_radius = 1.0
		mesh.height = 1.5
		_entity_body_3d(root, cylinder, mesh, 0.75, gold)
	var ring := _selection_ring(root, is_2d, 1.6 if not is_2d else 32.0)
	var components := _components(root)
	_selectable(components, root, ring)
	var collectable := _scripted(Node.new(), COLLECTABLE, "Collectable")
	collectable.set("resource_type", "gold")
	collectable.set("resource_amount", 1000)
	_add(components, collectable)
	return root


## The entity root: a body in 3D (CharacterBody3D for units, StaticBody3D otherwise) on the entity layer,
## a Node2D in 2D (its pick body is a child), with `script` and `params.team`.
static func _entity_root(p: Dictionary, script: String, is_static: bool) -> Node:
	var root: Node
	if int(p["dimension"]) == 2:
		root = Node2D.new()
	else:
		var body: CollisionObject3D = StaticBody3D.new() if is_static else CharacterBody3D.new()
		body.collision_layer = ENTITY_LAYER
		body.collision_mask = 0
		root = body
	_scripted(root, script, node_name(p["name"]))
	root.set("team", int(p["team"]))
	return root


static func _entity_body_3d(root: Node, shape: Shape3D, mesh: Mesh, height: float, color: Color) -> void:
	var collision := CollisionShape3D.new()
	collision.name = "Shape"
	collision.shape = shape
	collision.position.y = height
	_add(root, collision)
	var visual := MeshInstance3D.new()
	visual.name = "Placeholder"
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	mesh.material = material
	visual.mesh = mesh
	visual.position.y = height
	_add(root, visual)


static func _entity_body_2d(root: Node, shape: Shape2D) -> void:
	var body := StaticBody2D.new()
	body.name = "Body"
	body.collision_layer = ENTITY_LAYER
	body.collision_mask = 0
	_add(root, body)
	var collision := CollisionShape2D.new()
	collision.name = "Shape"
	collision.shape = shape
	_add(body, collision)


static func _placeholder_2d(root: Node, points: PackedVector2Array, color: Color) -> void:
	var visual := Polygon2D.new()
	visual.name = "Placeholder"
	visual.polygon = points
	visual.color = color
	_add(root, visual)


## The node SelectableComponent shows while selected: the addon's selection ring (3D, scaled to `size`
## metres) or a ring outline of radius `size` pixels (2D). Hidden until selected.
static func _selection_ring(root: Node, is_2d: bool, size: float) -> Node:
	var ring: Node
	if is_2d:
		var line := Line2D.new()
		var points := _circle_points(size)
		points.append(points[0])
		line.points = points
		line.width = 2.0
		line.default_color = Color(1.0, 1.0, 0.3)
		ring = line
	else:
		var sprite: Node3D = load(SELECTION_RING_SCENE).instantiate()
		sprite.scale = Vector3.ONE * 1.3 * size
		sprite.position.y = 0.05
		ring = sprite
	ring.name = "SelectionRing"
	ring.set("visible", false)
	_add(root, ring)
	return ring


static func _components(root: Node) -> Node:
	var components := Node.new()
	components.name = "Components"
	_add(root, components)
	return components


static func _selectable(components: Node, root: Node, ring: Node) -> void:
	var selectable := _scripted(Node.new(), SELECTABLE, "Selectable")
	selectable.set("root_entity", root)
	selectable.set("selection_sprite", ring)
	_add(components, selectable)


static func _damageable(components: Node, health: int) -> void:
	var damageable := _scripted(Node.new(), DAMAGEABLE, "Health")
	damageable.set("max_health", health)
	_add(components, damageable)


static func _circle(radius: float) -> CircleShape2D:
	var circle := CircleShape2D.new()
	circle.radius = radius
	return circle


static func _circle_points(radius: float, count: int = 16) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in count:
		points.append(Vector2.from_angle(TAU * i / count) * radius)
	return points


static func _team_color(p: Dictionary) -> Color:
	return TEAM_COLORS[int(p["team"]) % TEAM_COLORS.size()]


# --- Writing -----------------------------------------------------------------------------------------

## The root node name for `name`: "forest map" -> "ForestMap".
static func node_name(name: String) -> String:
	return file_base(name).to_pascal_case()


static func _write_map(p: Dictionary, files: PackedStringArray, written: Array) -> String:
	var is_2d := int(p["dimension"]) == 2
	var selection_events := EventChannel.new()
	selection_events.domain = &"selection"
	var problem := _save_resource(selection_events, files[1], written)
	if not problem.is_empty():
		return problem
	var order_events := EventChannel.new()
	order_events.domain = &"orders"
	problem = _save_resource(order_events, files[2], written)
	if not problem.is_empty():
		return problem
	var grid_error := []
	var grid := build_grid(int(p["map_width"]), int(p["map_height"]), CELL_2D if is_2d else CELL_3D, grid_error)
	if grid == null:
		return "Cannot build the navigation grid: %s" % grid_error[0]
	problem = _save_resource(grid, files[3], written)
	if not problem.is_empty():
		return problem
	var unit_params := p.duplicate()
	unit_params["name"] = String(p["name"]) + " unit"
	unit_params["attack"] = MELEE
	unit_params["speed"] = 0.0
	unit_params["health"] = DEFAULTS["health"]
	problem = _write_unit(resolve(unit_params), files[4], files[5], written)
	if not problem.is_empty():
		return problem
	var map := build_map(p, load(files[1]), load(files[2]), load(files[3]), load(files[4]))
	return _save_scene(map, files[0], written)


static func _write_unit(p: Dictionary, scene_path: String, profile_path: String, written: Array) -> String:
	var problem := _save_resource(build_movement_profile(p), profile_path, written)
	if not problem.is_empty():
		return problem
	return _save_scene(build_unit(p, load(profile_path)), scene_path, written)


## Removes the files in `written`, keeping in it those that could not be removed. Returns "" or the
## removal problems, to append to the save error.
static func _remove_written(written: Array) -> String:
	var problems := PackedStringArray()
	var kept := []
	for path: String in written:
		var error := DirAccess.remove_absolute(path)
		if error != OK:
			problems.append("cannot remove %s (%s)" % [path, error_string(error)])
			kept.append(path)
	written.assign(kept)
	return "" if problems.is_empty() else " Also " + ", ".join(problems) + "."


static func _save_resource(resource: Resource, path: String, written: Array) -> String:
	var error := ResourceSaver.save(resource, path)
	if error != OK:
		return "Cannot save %s (%s)." % [path, error_string(error)]
	written.append(path)
	return ""


## Packs `root` (and frees it) into `path`.
static func _save_scene(root: Node, path: String, written: Array) -> String:
	var scene := PackedScene.new()
	var error := scene.pack(root)
	root.free()
	if error != OK:
		return "Cannot pack %s (%s)." % [path, error_string(error)]
	error = ResourceSaver.save(scene, path)
	if error != OK:
		return "Cannot save %s (%s)." % [path, error_string(error)]
	written.append(path)
	return ""


## `node` with `script` attached and named `name`. Attaching to an existing node (not Script.new()) keeps
## the editor from running a script that is not a tool script.
static func _scripted(node: Node, script: String, name: String) -> Node:
	node.set_script(load(script))
	node.name = name
	return node


## Adds `child` under `parent`, owned by the scene root so it is saved. An instanced prefab keeps its own
## children (they stay part of the instance). `surface` puts it in SURFACE_GROUP, saved with the scene.
static func _add(parent: Node, child: Node, surface: bool = false) -> void:
	parent.add_child(child)
	var root := parent if parent.owner == null else parent.owner
	child.owner = root
	if surface:
		child.add_to_group(SURFACE_GROUP, true)
