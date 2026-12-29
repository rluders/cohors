@icon("res://addons/cohors/icons/minimap.svg")
class_name MinimapFrame
extends PanelContainer
## The HUD minimap frame (#416): a panel around the existing Minimap (`Minimap` child, an instance of
## features/vision/minimap.tscn) that ties it to the HUD. Instance minimap_frame.tscn below a HudContext (or
## point `context_path` at one).
##
## - Left click or left drag on the map moves `camera` there: the Minimap does it (pan_to).
## - Right click issues the current order at the map point through the context's CommandManager
##   (MinimapFrameModel.order_at): the targeted order while targeting (#408), otherwise the right-click order,
##   with Shift appending. The point is the Minimap's own conversion (Minimap.local_to_world), lifted to the
##   ground (y = the Minimap's `ground_height`) in 3D.
## - The Minimap draws the camera footprint; the frame takes its colour from the theme.
## - Attack alerts: a hit on one of the local team's entities (E-04 on the context's `combat_channel`) pings
##   its place, throttled (see MinimapFrameModel). A one-shot Timer removes each ping when it expires; there is
##   no _process.
##
## `vision_manager` and `camera` are the Minimap's: set them here (before the frame enters the tree, as the
## Minimap reads the fog at its _ready), and the frame passes them on. The Minimap's selection rings follow the
## context's `selection`. The look is the theme's type variation `HudMinimapPing` (ping_color, footprint_color,
## ping_radius, ping_width), so a theme swap restyles the pings and the footprint. The panel stops the mouse.

const PING_VARIATION := &"HudMinimapPing"

## The HudContext to read; empty uses the nearest ancestor HudContext.
@export var context_path: NodePath
## The Minimap's fog and visibility source; passed to it.
@export var vision_manager: VisionManager:
	set(value):
		vision_manager = value
		_forward()
## The CameraController (3D) or CameraController2D the Minimap pans and outlines; passed to it.
@export var camera: Node:
	set(value):
		camera = value
		_forward()
## The size of the map inside the frame; match the map's aspect.
@export var minimap_size := Vector2(200, 200):
	set(value):
		minimap_size = value
		_forward()
## Pings attack alerts; read when the frame binds.
@export var show_alerts := true
## Seconds an alert keeps hits near it from pinging again.
@export_range(0.0, 120.0, 0.5, "suffix:s") var alert_interval := 8.0:
	set(value):
		alert_interval = value
		model.alert_interval = value
## World units around an alert where hits are throttled.
@export var alert_radius := 10.0:
	set(value):
		alert_radius = value
		model.alert_radius = value
## Seconds a ping shows.
@export_range(0.1, 60.0, 0.1, "suffix:s") var ping_duration := 3.0:
	set(value):
		ping_duration = value
		model.ping_duration = value

var model := MinimapFrameModel.new()
var context: HudContext
var minimap: Minimap

var _pings: Control
var _timer: Timer
var _bind_pending := false


func _enter_tree() -> void:
	_forward()
	if is_node_ready():  # back in the tree after a move: find the context again
		_attach()


func _ready() -> void:
	_forward()
	if minimap == null:
		push_warning("%s: no Minimap child; instance minimap_frame.tscn rather than the script alone." % name)
		return
	_pings = minimap.get_node_or_null(^"Pings") as Control
	if _pings != null:
		_pings.draw.connect(_draw_pings)
		# Deferred: during the theme change the pings still read the old theme.
		_pings.theme_changed.connect(_apply_theme, CONNECT_DEFERRED)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(_on_timer)
	add_child(_timer, false, Node.INTERNAL_MODE_BACK)
	minimap.minimap_clicked.connect(_on_minimap_clicked)
	model.pings_changed.connect(_on_pings_changed)
	_apply_theme()
	_attach()


func _exit_tree() -> void:
	if context != null and context.bound.is_connected(rebind):
		context.bound.disconnect(rebind)
	context = null
	_bind_pending = false
	model.release()


func _attach() -> void:
	if minimap == null:
		return
	context = HudContext.find_for(self, context_path)
	if context != null:
		context.bound.connect(rebind)
	# Bind now when the context already has the CommandManager; otherwise at the end of the frame, so a game
	# that calls HudContext.bind() in its own _ready (after this one) gets no warning.
	if context != null and context.has_module(&"commands"):
		rebind()
	else:
		_bind_pending = true
		_bind_later.call_deferred()


## Reads the context again (after HudContext.bind()); `bound` calls it.
func rebind() -> void:
	_bind_pending = false
	model.alerts_enabled = show_alerts
	model.registry = EntityRegistry.find_for(self)
	model.bind(context)
	if context != null and context.selection != null:
		minimap.selection_manager = context.selection


## The world point a right click at the map-plane point `plane_position` orders to: Vector3 on the ground
## (`Minimap.ground_height`) when the world is 3D (a CameraController, or a Camera3D in this viewport),
## else the Vector2 itself.
func map_point(plane_position: Vector2) -> Variant:
	var three_d: bool
	if minimap.camera != null:
		three_d = minimap.camera is CameraController
	else:  # the picking seam's dimension, as the CommandManager picks (C-03)
		three_d = Picking.for_viewport(get_viewport()).get_dimension() == SpatialDimension.DIM_3D
	if three_d:
		return Vector3(plane_position.x, minimap.ground_height, plane_position.y)
	return plane_position


func _on_minimap_clicked(world_position: Vector2, button: int) -> void:
	if button == MOUSE_BUTTON_RIGHT:
		model.order_at(map_point(world_position))


func _bind_later() -> void:
	if _bind_pending and is_inside_tree():
		rebind()


func _forward() -> void:
	if minimap == null:
		minimap = get_node_or_null(^"Minimap") as Minimap
	if minimap == null:
		return
	if vision_manager != null:
		minimap.vision_manager = vision_manager
	if camera != null:
		minimap.camera = camera
	minimap.custom_minimum_size = minimap_size


func _on_pings_changed() -> void:
	_schedule()
	if _pings != null:
		_pings.queue_redraw()


func _on_timer() -> void:
	model.expire()
	_schedule()  # a timer that fired a little early waits for the rest


func _schedule() -> void:
	var next := model.next_expiry()
	if next >= 0:
		_timer.start(maxf(next / 1000.0, 0.01))
	else:
		_timer.stop()


func _apply_theme() -> void:
	if _pings == null:
		return
	if _pings.has_theme_color(&"footprint_color"):
		minimap.footprint_color = _pings.get_theme_color(&"footprint_color")
	_pings.queue_redraw()


func _draw_pings() -> void:
	if minimap.vision_manager == null:
		return
	var color := _pings.get_theme_color(&"ping_color")
	var radius := float(_pings.get_theme_constant(&"ping_radius"))
	var width := float(maxi(_pings.get_theme_constant(&"ping_width"), 1))
	for position in model.get_pings():
		var at := minimap.world_to_minimap(position) * _pings.size
		_pings.draw_arc(at, radius, 0.0, TAU, 24, color, width, true)
		_pings.draw_circle(at, maxf(radius * 0.3, 1.0), color)
