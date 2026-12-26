@tool
@icon("res://addons/cohors/icons/minimap.svg")
extends TextureRect
## Minimap: the fog of the main view plus one marker per entity the observing team can see (C-15).
##
## Presentation only. It owns no visibility state: fog comes from the VisionManager's fog ImageTexture
## (the same one the main view uses), and markers come from the EntityRegistry (C-01) filtered by
## VisionManager.is_entity_visible, so a live enemy outside vision is never drawn. Selection rings come
## from the SelectionManager (E-02 state). Markers are drawn in this control's own canvas pass; no node
## is created per unit. With the manager's `team_memory` set, remembered enemies out of sight get a hollow
## "last seen here" mark at their last known place (`show_last_seen`), never at where they are now.
##
## Input: a left click or left drag centres `camera` on the point under the cursor, and any mouse button
## press emits `minimap_clicked` so a game can map, say, right click to a move order. With a `camera`
## set, its footprint (what the main view shows) is drawn as a closed outline.
##
## Background: `background_color` fills the map, and an optional `background_texture` (a picture of the
## ground) is stretched over the whole map rectangle on top of it. Both sit below the fog and the
## markers, and both can be changed at runtime.
class_name Minimap

## A mouse button was pressed on the minimap; `world_position` is the map-plane point under the cursor
## (x, z in 3D; x, y in 2D) and `button` its MouseButton.
signal minimap_clicked(world_position : Vector2, button : int)

## Fog source and visibility filter.
@export var vision_manager : VisionManager
## Optional: selected entities get a ring.
@export var selection_manager : SelectionManager
## Pixel size of the offscreen texture the fog is composed into.
@export var resolution : Vector2i = Vector2i(256, 256):
	set(value):
		resolution = Vector2i(maxi(1, value.x), maxi(1, value.y))
		if is_node_ready():
			_apply_resolution()
@export_range(1.0, 16.0, 0.5, "suffix:px") var marker_size : float = 3.0
@export var selection_color : Color = Color.WHITE
## Colors by team index; teams past the end use the last entry.
@export var team_colors : Array[Color] = [Color(0.0, 0.61, 0.92), Color(0.92, 0.35, 0.1)]
## Optional: the CameraController (3D) or CameraController2D the minimap pans and outlines. Without one,
## the footprint is not drawn and clicks only emit `minimap_clicked`.
@export var camera : Node
## Draws a hollow "last seen here" mark at every enemy the observing team remembers but does not see now. Needs
## the vision manager's `team_memory` (#454).
@export var show_last_seen : bool = true
## Height of the ground plane in 3D: the footprint is projected onto it and panning centres on it.
@export var ground_height : float = 0.0
@export var footprint_color : Color = Color("f0dbaf")
@export_range(0.5, 8.0, 0.1, "suffix:px") var footprint_width : float = 1.2
## Fills the map below the fog; shows through where `background_texture` is transparent or unset.
@export var background_color : Color = Color(1, 0, 0, 1):
	set(value):
		background_color = value
		if is_node_ready():
			_apply_background()
## Optional picture of the ground, stretched over the whole map rectangle (0..1 of `fog_size`), below
## the fog and the markers. Null draws only `background_color`.
@export var background_texture : Texture2D:
	set(value):
		background_texture = value
		if is_node_ready():
			_apply_background()

var _registry : EntityRegistry
## Markers of the last refresh, parallel arrays: EntityId, minimap position (0..1 of the map), color.
var _marker_ids : PackedInt64Array = PackedInt64Array()
var _marker_uv : PackedVector2Array = PackedVector2Array()
var _marker_colors : PackedColorArray = PackedColorArray()
var _marker_selected : PackedByteArray = PackedByteArray()
## Camera footprint of the last refresh, in minimap coordinates (0..1 of the map); empty when not drawn.
var _footprint : PackedVector2Array = PackedVector2Array()
var _last_seen_ids : PackedInt64Array = PackedInt64Array()
var _last_seen_uv : PackedVector2Array = PackedVector2Array()
var _last_seen_colors : PackedColorArray = PackedColorArray()

## The fog texture, multiplied over the minimap background.
var fog_texture : Texture2D :
	set(value):
		var fog_node := find_child("FogOfWarTexture") as TextureRect
		if fog_node != null:
			fog_node.texture = value
		else:
			push_error("FogOfWarTexture node not found in Minimap. Minimap Node Name: " + self.name)
	get:
		var fog_node := find_child("FogOfWarTexture") as TextureRect
		return fog_node.texture if fog_node != null else null


func _ready() -> void:
	# Laid out in the editor too: the minimap texture shows the composed viewport there.
	_apply_resolution()
	_apply_background()
	if NodeWarnings.idle_in_editor(self):
		return
	if vision_manager == null:
		push_error("Minimap missing VisionManager – minimap will be disabled. Minimap Node Name: " + self.name)
		set_physics_process(false)
		return
	# The manager's fog ImageTexture: the same object for its lifetime, re-uploaded only on vision changes.
	fog_texture = vision_manager.get_fog_image_texture()


## The scene tree warnings (#398): the VisionManager the fog and the markers come from.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if vision_manager == null:
		warnings.append("vision_manager is empty: the minimap is disabled at ready. Assign the world's VisionManager.")
	if find_child("FogOfWarTexture") == null:
		warnings.append("There is no FogOfWarTexture child to draw the fog in: instance minimap.tscn instead of adding a bare Minimap.")
	return warnings


func _physics_process(_delta : float) -> void:
	refresh()


## Rebuilds the marker list now and schedules a redraw. Called every physics frame; tests call it directly.
func refresh() -> void:
	_marker_ids.clear()
	_marker_uv.clear()
	_marker_colors.clear()
	_marker_selected.clear()
	_last_seen_ids.clear()
	_last_seen_uv.clear()
	_last_seen_colors.clear()
	_footprint = camera_footprint()
	if vision_manager == null or vision_manager.get_vision_grid() == null:
		queue_redraw()
		return
	if _registry == null or not is_instance_valid(_registry):
		_registry = EntityRegistry.find_for(self)
	if _registry != null:
		for id in _registry.live_ids():
			var entity := _registry.resolve(id) as Node
			if entity == null or not vision_manager.is_entity_visible(id):
				continue
			var uv := world_to_minimap(_plane_position(entity))
			var team = entity.get("team")
			_add_marker(id, uv, _team_color(entity, int(team) if team != null else 0))
	_add_simulation_markers()
	_add_last_seen_markers()
	queue_redraw()


# Remembered enemies (TeamMemoryBridge sightings of the observing team) that are not in sight now.
func _add_last_seen_markers() -> void:
	var memory : RefCounted = vision_manager.team_memory
	if not show_last_seen or memory == null:
		return
	for sighting in memory.get_sightings(vision_manager.observing_team):
		var id : int = sighting["id"]
		if vision_manager.is_entity_visible(id):
			continue
		_last_seen_ids.append(id)
		_last_seen_uv.append(world_to_minimap(sighting["position"]))
		_last_seen_colors.append(_team_color(null, int(sighting["team"])))


func _add_simulation_markers() -> void:
	var simulation := vision_manager.simulation
	if simulation == null:
		return
	var snapshot := simulation.get_snapshot()
	var ids : PackedInt64Array = snapshot.get_ids()
	var positions : PackedVector2Array = snapshot.get_positions()
	var own : bool = vision_manager.simulation_team == vision_manager.observing_team
	for i in ids.size():
		if own or vision_manager.is_entity_visible(ids[i]):
			_add_marker(ids[i], world_to_minimap(positions[i]), _team_color(null, vision_manager.simulation_team))


func _add_marker(id : int, uv : Vector2, color : Color) -> void:
	_marker_ids.append(id)
	_marker_uv.append(uv)
	_marker_colors.append(color)
	_marker_selected.append(1 if selection_manager != null and selection_manager.is_selected(id) else 0)


## Maps a world position on the map plane to 0..1 across the map, clamped to the map bounds.
func world_to_minimap(plane_position : Vector2) -> Vector2:
	var map := Vector2(vision_manager.fog_size)
	if map.x <= 0.0 or map.y <= 0.0 or not plane_position.is_finite():
		return Vector2.ZERO
	return (plane_position / map).clamp(Vector2.ZERO, Vector2.ONE)


## Inverse of world_to_minimap: maps 0..1 across the map (clamped) to a world position on the map plane.
func minimap_to_world(minimap_position : Vector2) -> Vector2:
	if vision_manager == null or not minimap_position.is_finite():
		return Vector2.ZERO
	return minimap_position.clamp(Vector2.ZERO, Vector2.ONE) * Vector2(vision_manager.fog_size)


## The map-plane point under `local_position` (this control's coordinates), clamped to the map.
func local_to_world(local_position : Vector2) -> Vector2:
	if size.x <= 0.0 or size.y <= 0.0:
		return Vector2.ZERO
	return minimap_to_world(local_position / size)


func _gui_input(event : InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	if event is InputEventMouseButton and event.pressed and not _is_wheel(event.button_index):
		var world := local_to_world(event.position)
		if event.button_index == MOUSE_BUTTON_LEFT:
			pan_to(world)
		minimap_clicked.emit(world, event.button_index)
		accept_event()
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		pan_to(local_to_world(event.position))
		accept_event()


## Centres `camera` on `world_position` (a map-plane point); does nothing without a camera.
func pan_to(world_position : Vector2) -> void:
	if camera is CameraController:
		(camera as CameraController).center_on(Vector3(world_position.x, ground_height, world_position.y))
	elif camera is CameraController2D:
		(camera as CameraController2D).center_on(world_position)


## What the camera sees, in minimap coordinates (0..1 of the map, clamped): in 3D the four screen
## corners projected on the ground plane, in 2D the visible rect. Empty without a camera, or when a
## corner ray is parallel to the ground or points away from it (the view reaches the horizon).
func camera_footprint() -> PackedVector2Array:
	var corners := PackedVector2Array()
	if vision_manager == null or camera == null or not camera.is_inside_tree():
		return corners
	if camera is CameraController:
		var camera_3d : Camera3D = (camera as CameraController).camera
		if camera_3d == null or not camera_3d.is_inside_tree():
			return corners
		var screen := camera_3d.get_viewport().get_visible_rect().size
		for point in [Vector2.ZERO, Vector2(screen.x, 0.0), screen, Vector2(0.0, screen.y)]:
			var origin := camera_3d.project_ray_origin(point)
			var direction := camera_3d.project_ray_normal(point)
			if absf(direction.y) < 0.0001:
				return PackedVector2Array()
			var distance := (ground_height - origin.y) / direction.y
			if distance < 0.0:
				return PackedVector2Array()
			var hit := origin + direction * distance
			corners.append(world_to_minimap(Vector2(hit.x, hit.z)))
	elif camera is CameraController2D:
		var camera_2d := camera as CameraController2D
		var half := camera_2d.get_viewport_rect().size / camera_2d.zoom * 0.5
		var center := camera_2d.get_screen_center_position()
		for offset in [Vector2(-half.x, -half.y), Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)]:
			corners.append(world_to_minimap(center + offset))
	return corners


## Camera footprint of the last refresh, in minimap coordinates.
func get_camera_footprint() -> PackedVector2Array:
	return _footprint


func _is_wheel(button : int) -> bool:
	return button == MOUSE_BUTTON_WHEEL_UP or button == MOUSE_BUTTON_WHEEL_DOWN \
		or button == MOUSE_BUTTON_WHEEL_LEFT or button == MOUSE_BUTTON_WHEEL_RIGHT


## Number of markers the last refresh produced.
func get_marker_count() -> int:
	return _marker_ids.size()


func get_marker_ids() -> PackedInt64Array:
	return _marker_ids


## The remembered enemies the last refresh marked "last seen here", in sighting order.
func get_last_seen_ids() -> PackedInt64Array:
	return _last_seen_ids


## Color of the marker for `id`; Color.TRANSPARENT when there is none.
func get_marker_color(id : int) -> Color:
	var i := _marker_ids.find(id)
	return _marker_colors[i] if i >= 0 else Color.TRANSPARENT


func is_marker_selected(id : int) -> bool:
	var i := _marker_ids.find(id)
	return i >= 0 and _marker_selected[i] == 1


func _team_color(entity : Node, team : int) -> Color:
	if entity != null and entity.has_method("get_team_color"):
		return entity.get_team_color()
	if team_colors.is_empty():
		return Color.WHITE
	return team_colors[clampi(team, 0, team_colors.size() - 1)]


func _plane_position(node : Node) -> Vector2:
	if node is Node3D:
		var p : Vector3 = node.global_position
		return Vector2(p.x, p.z)
	if node is Node2D:
		return node.global_position
	return Vector2.INF


func _apply_resolution() -> void:
	var viewport := find_child("CombinedViewport") as SubViewport
	if viewport != null:
		viewport.size = resolution
	var fog_node := find_child("FogOfWarTexture") as TextureRect
	if fog_node != null:
		fog_node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		fog_node.stretch_mode = TextureRect.STRETCH_SCALE
		fog_node.position = Vector2.ZERO
		fog_node.size = Vector2(resolution)
	var background_node := find_child("BackgroundTexture") as TextureRect
	if background_node != null:
		background_node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		background_node.stretch_mode = TextureRect.STRETCH_SCALE
		background_node.position = Vector2.ZERO
		background_node.size = Vector2(resolution)


func _apply_background() -> void:
	var color_node := find_child("BackgroundColor") as ColorRect
	var background_node := find_child("BackgroundTexture") as TextureRect
	if color_node == null or background_node == null:
		push_error("Minimap background nodes not found. Minimap Node Name: " + self.name)
		return
	color_node.color = background_color
	background_node.texture = background_texture
	background_node.visible = background_texture != null


# One canvas pass for every marker, over the fog-composed texture.
func _draw() -> void:
	var area := size
	for i in _marker_ids.size():
		var at := _marker_uv[i] * area
		draw_rect(Rect2(at - Vector2.ONE * marker_size * 0.5, Vector2.ONE * marker_size), _marker_colors[i])
		if _marker_selected[i] == 1:
			draw_arc(at, marker_size, 0.0, TAU, 16, selection_color, 1.0)
	for i in _last_seen_ids.size():
		var at := _last_seen_uv[i] * area
		draw_rect(Rect2(at - Vector2.ONE * marker_size * 0.5, Vector2.ONE * marker_size), _last_seen_colors[i], false, 1.0)
	if _footprint.size() == 4:
		var outline := PackedVector2Array()
		for corner in _footprint:
			outline.append(corner * area)
		outline.append(outline[0])
		draw_polyline(outline, footprint_color, footprint_width, true)
