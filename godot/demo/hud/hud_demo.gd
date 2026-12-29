extends "res://demo/base_builder/base_builder_demo.gd"
## HUD demo (#416): the base-builder scenario with every HUD piece of #401 that exists on screen, in 2D and
## 3D, below one HudContext: the ResourceBar (top right), the SelectionPanel (bottom left), the ControlGroupBar
## (bottom centre), the ProductionQueue (right) and the MinimapFrame (bottom right). Y swaps the HUD theme
## between the neutral hud_theme.tres and hud_theme_alt.tres: the look changes, nothing else.
##
## The base builder already registers its hosts in an EntityRegistry and has a SelectionManager (box select,
## control groups) and a CommandManager (the production queue's Set rally). This demo adds:
## - A DamageableComponent on every host, on `combat_channel` (E-04): the selection panel's bars, the minimap's
##   attack alerts and the control groups (SelectionManager.combat_events) follow it.
## - Footmen that see (`sight_range`, so they reveal the fog on the minimap) and take CommandManager MOVE and
##   ATTACK_MOVE orders (Shift appends a waypoint). Space selects every footman.
## - A ground collider (group `surface`): a right click on the ground orders the selection, and the selected
##   building rallies there; M starts MOVE targeting (#408): a left click on the ground or a right click on the
##   minimap ends it. With nothing selected a right click rallies the building, as in the base builder.
## - A camera rig (CameraController / CameraController2D) the minimap pans (left click or drag) and outlines,
##   and that a double-clicked control group centres.
## - Raids: every RAID_EVERY seconds (and on T) something hits one of your entities on the combat channel;
##   the minimap pings it, throttled per place.
##
## The Minimap and the VisionManager map the world from (0, 0) to `fog_size`. The 2D world is in pixels
## from (0, 0) already; in 3D the scene root (a Node3D) sits at OFFSET_3D, so the base builder's world
## around its origin lands inside the map. Local ground points (the base builder's) and global ones (the
## picking's, the minimap's, the orders') differ by that offset, which ground_of_world() takes off.

const SELECTION_PANEL_SCENE := "res://addons/cohors/ui/selection_panel/selection_panel.tscn"
const MINIMAP_FRAME_SCENE := "res://addons/cohors/ui/minimap_frame/minimap_frame.tscn"
const CAMERA_RIG_SCENE := "res://addons/cohors/features/camera/camera_controller.tscn"
const ALT_THEME := "res://demo/hud/hud_theme_alt.tres"
## Where the 3D root sits: the base builder's world around its origin, inside the map.
const OFFSET_3D := Vector3(12, 0, 7)
## The map the Minimap and the VisionManager cover: world units in 3D, pixels in 2D (cells of CELL_2D).
const MAP_3D := Vector2i(24, 14)
const MAP_2D := Vector2i(1152, 648)
const CELL_2D := 16.0
const RAID_EVERY := 4.0
const RAID_DAMAGE := 5
const UNIT_HEALTH := 60
const HOST_HEALTH := 500
## World units a footman sees (pixels in 2D: times GenreDemoView.SCALE_2D).
const SIGHT := 6.0
## The minimap's colours: the ground below the fog.
const MINIMAP_GROUND := Color(0.16, 0.26, 0.16)

var combat_channel := EventChannel.new()
var orders_channel := EventChannel.new()
var selection_panel: SelectionPanel
var minimap_frame: MinimapFrame
## The CameraController (3D) or CameraController2D the minimap pans.
var camera_rig: Node
var theme_button: Button
## Raids so far (each a hit on one of your entities).
var raids := 0

var _raid_timer := 0.0
var _routes := {} # unit -> Array of ground waypoints after its current walk
var _alt_theme: Theme


func _ready() -> void:
	combat_channel.domain = &"combat"
	combat_channel.warn_without_listeners = false
	orders_channel.domain = &"orders"
	orders_channel.warn_without_listeners = false
	_alt_theme = load(ALT_THEME)
	if dimension == 3:
		set(&"position", OFFSET_3D)  # the root is a Node3D in hud_3d.tscn
	super()
	_make_ground()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo:
		match key.keycode:
			KEY_SPACE:
				select_footmen()
			KEY_Y:
				swap_theme()
			KEY_T:
				raid()
			KEY_M:
				commands.begin_targeting(Command.MOVE)
			_:
				return
		get_viewport().set_input_as_handled()
		return
	# With nothing selected, a right click rallies the building (the CommandManager has no one to order).
	if selection.get_selected_ids().is_empty() and event.is_action_pressed(&"command") and event is InputEventMouse:
		var world: Variant = Picking.for_viewport(get_viewport()).screen_to_world((event as InputEventMouse).position)
		if world != null:
			rally_at(ground_of_world(world))


## Selects every footman, in EntityId order.
func select_footmen() -> void:
	var ids: Array[int] = []
	ids.assign(unit_ids)
	ids.sort()
	selection.select_ids(ids)


## Swaps the HUD theme between the neutral one and hud_theme_alt.tres. Returns the theme now in use.
func swap_theme() -> Theme:
	hud.theme = load(HudContext.DEFAULT_THEME) if hud.theme == _alt_theme else _alt_theme
	return hud.theme


## Hits one of your entities on the combat channel, the oldest footman first, then the building, in turn.
## False when there is nothing to hit.
func raid() -> bool:
	var targets: Array[Node] = []
	for unit in units:
		if _health_of(unit).current_health > RAID_DAMAGE:
			targets.append(unit)
	if building != null:
		targets.append(building)
	if targets.is_empty():
		return false
	var target: Node = targets[raids % targets.size()]
	raids += 1
	var health := _health_of(target)
	return health != null and health.apply_damage(RAID_DAMAGE) > 0


## A footman's order (its host's `on_command`): walk to the point, or append it to the unit's route with Shift.
func on_unit_order(unit: Node, command: StringName, target: Variant, policy: int) -> void:
	if not command in [Command.MOVE, Command.ATTACK_MOVE] or target == null:
		return
	var ground := ground_of_world(target)
	if policy == Command.POLICY_APPEND and (move_target(unit) != Vector2.INF or _routes.has(unit)):
		(_routes.get_or_add(unit, []) as Array).append(ground)
		return
	_routes.erase(unit)
	walk_to(unit, ground)


## The base builder's ground point of a global world point (picking, minimap, orders).
func ground_of_world(world: Variant) -> Vector2:
	if world is Vector3:
		var local := (world as Vector3) - OFFSET_3D
		return Vector2(local.x, local.z)
	return GenreDemoView.to_ground(dimension, world)


## The ground point under the mouse (the console's `spawn`), as the base builder's, offset in 3D.
func cursor_ground() -> Vector2:
	var world: Variant = Picking.for_viewport(get_viewport()).screen_to_world(get_viewport().get_mouse_position())
	if world != null:
		var ground := ground_of_world(world)
		if ground.is_finite():
			return ground
	return super()


func step() -> void:
	super()
	for unit: Node in _routes.keys():
		if move_target(unit) == Vector2.INF:
			var route: Array = _routes[unit]
			walk_to(unit, route.pop_front())
			if route.is_empty():
				_routes.erase(unit)
	_raid_timer += STEP
	if _raid_timer >= RAID_EVERY:
		_raid_timer -= RAID_EVERY
		raid()


## Removes the oldest footman; its route goes with it.
func remove_unit() -> bool:
	if not units.is_empty():
		_routes.erase(units[0])
	return super()


## A footman that sees and takes orders: the base builder's unit, a viewer of the VisionManager whose
## CommandManager orders reach on_unit_order.
func spawn_unit(entry: CatalogEntry, team: int, ground: Vector2) -> Node:
	var unit := super(entry, team, ground)
	if unit == null:
		return null
	unit.sight_range = SIGHT if dimension == 3 else SIGHT * GenreDemoView.SCALE_2D
	_health_of(unit).set_max_health(UNIT_HEALTH, DamageableComponent.MaxHealthPolicy.KEEP_RATIO)
	unit.on_command = func(command: String, target: Variant, context: Dictionary) -> void:
		on_unit_order(unit, StringName(command), target, int(context.get("policy", Command.POLICY_REPLACE)))
	return unit


# Every host (the building, the mine, each footman) can be hit: a DamageableComponent on the combat channel,
# set up before the host enters the tree.
func _make_host(ground: Vector2, selectable := true) -> Node:
	var host := super(ground, selectable)
	var health := DamageableComponent.new()
	health.max_health = HOST_HEALTH
	health.is_repairable = false
	health.event_channel = combat_channel
	host.get_node(^"Components").add_child(health)
	health.owner = host
	return host


# The building's command (a right click with it selected, the production queue's Set rally): the order's point
# is global, the base builder's rally is on its own ground, so the 3D offset comes off first.
func _on_building_command(command: String, target: Variant, context: Dictionary) -> void:
	if command == "move" and target != null:
		rally_at(ground_of_world(target))
		return
	super(command, target, context)


func _health_of(host: Node) -> DamageableComponent:
	return BaseComponent.find_on(host, DamageableComponent) as DamageableComponent


func _make_camera() -> void:
	if dimension == 3:
		var rig: CameraController = (load(CAMERA_RIG_SCENE) as PackedScene).instantiate()
		rig.edge_scroll_enabled = false
		add_child(rig)
		rig.position = rig.centering_position(OFFSET_3D)
		camera_rig = rig
		var light := DirectionalLight3D.new()
		add_child(light)
		light.rotation_degrees = Vector3(-60, 30, 0)
	else:
		var camera := CameraController2D.new()
		camera.edge_scroll_enabled = false
		camera.map_bounds = Rect2(Vector2.ZERO, Vector2(MAP_2D))
		camera.zoom = Vector2(1.25, 1.25)
		add_child(camera)
		camera.center_on(GenreDemoView.ORIGIN_2D)
		camera_rig = camera


func _make_vision() -> void:
	vision = VisionManager.new()
	vision.fog_size = MAP_3D if dimension == 3 else MAP_2D
	vision.grid_cell_size = 1.0 if dimension == 3 else CELL_2D
	add_child(vision)


func _make_hud() -> void:
	super()
	# The base builder's managers: orders on a channel the selection panel reads, the rig as the control groups'
	# camera, destroyed members out of the groups.
	selection.camera = camera_rig
	selection.combat_events = combat_channel
	commands.order_events = orders_channel
	var layout := FormationLayout.new()
	layout.kind = FormationLayout.Kind.GRID
	layout.spacing = 1.2 if dimension == 3 else 1.2 * GenreDemoView.SCALE_2D
	commands.formation = layout
	# The context is bound and in the tree already: the widgets added below bind as they enter, so the channels
	# they need go on the context first.
	hud.combat_channel = combat_channel
	hud.orders_channel = orders_channel
	# The base builder's bottom corners hold the selection panel and the minimap here.
	control_group_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 8)
	control_group_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	production_queue.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
	production_queue.grow_vertical = Control.GROW_DIRECTION_BOTH
	selection_panel = (load(SELECTION_PANEL_SCENE) as PackedScene).instantiate()
	selection_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 8)
	selection_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hud.add_child(selection_panel)
	minimap_frame = (load(MINIMAP_FRAME_SCENE) as PackedScene).instantiate()
	minimap_frame.vision_manager = vision
	minimap_frame.camera = camera_rig
	var map := Vector2(MAP_3D if dimension == 3 else MAP_2D)
	minimap_frame.minimap_size = Vector2(240.0, 240.0 * map.y / map.x)
	minimap_frame.minimap.background_color = MINIMAP_GROUND
	minimap_frame.alert_radius = 4.0 if dimension == 3 else 4.0 * GenreDemoView.SCALE_2D
	minimap_frame.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
	minimap_frame.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	minimap_frame.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hud.add_child(minimap_frame)
	theme_button = Button.new()
	theme_button.text = "Swap theme (Y)"
	theme_button.tooltip_text = "Space: select every footman  right click: order (Shift: waypoint)  M: move targeting  T: raid  Y: swap theme"
	theme_button.focus_mode = Control.FOCUS_NONE
	theme_button.pressed.connect(swap_theme)
	theme_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 8)
	theme_button.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	theme_button.position.y += 44
	hud.add_child(theme_button)


# The ground the CommandManager picks (group `surface`): right click orders to it, targeting ends on it.
func _make_ground() -> void:
	if dimension == 3:
		var body := StaticBody3D.new()
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(MAP_3D.x, 0.1, MAP_3D.y)
		shape.shape = box
		body.add_child(shape)
		body.add_to_group(&"surface")
		add_child(body)
		body.position = Vector3(0, -0.05, 0)
	else:
		var body := StaticBody2D.new()
		var shape := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = Vector2(MAP_2D)
		shape.shape = rect
		body.add_child(shape)
		body.add_to_group(&"surface")
		add_child(body)
		body.position = Vector2(MAP_2D) / 2.0


func _refresh() -> void:
	super()
	_label.text += "\nHUD: Space: select every footman  right click: order (Shift: waypoint, A: attack-move)  M: move targeting  T: raid  Y: swap theme  minimap: left click or drag pans, right click orders"
