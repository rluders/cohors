@icon("res://addons/cohors/features/vision/minimap_icon.svg")
extends TextureRect
## Minimap: the fog of the main view plus one marker per entity the observing team can see (C-15).
##
## Presentation only. It owns no visibility state: fog comes from the VisionManager's texture (the
## same one the main view uses), and markers come from the EntityRegistry (C-01) filtered by
## VisionManager.is_entity_visible, so a live enemy outside vision is never drawn. Selection rings come
## from the SelectionManager (E-02 state). Markers are drawn in this control's own canvas pass; no node
## is created per unit.
class_name Minimap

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

var _registry : EntityRegistry
## Markers of the last refresh, parallel arrays: EntityId, minimap position (0..1 of the map), color.
var _marker_ids : PackedInt64Array = PackedInt64Array()
var _marker_uv : PackedVector2Array = PackedVector2Array()
var _marker_colors : PackedColorArray = PackedColorArray()
var _marker_selected : PackedByteArray = PackedByteArray()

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
	_apply_resolution()
	if vision_manager == null:
		push_error("Minimap missing VisionManager – minimap will be disabled. Minimap Node Name: " + self.name)
		set_physics_process(false)
		return
	var texture := vision_manager.get_fog_texture()
	if texture != null:
		fog_texture = texture
	else:
		push_error("Failed to retrieve fog of war texture. Minimap Node Name: " + self.name)


func _physics_process(_delta : float) -> void:
	refresh()


## Rebuilds the marker list now and schedules a redraw. Called every physics frame; tests call it directly.
func refresh() -> void:
	_marker_ids.clear()
	_marker_uv.clear()
	_marker_colors.clear()
	_marker_selected.clear()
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
	queue_redraw()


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


## Number of markers the last refresh produced.
func get_marker_count() -> int:
	return _marker_ids.size()


func get_marker_ids() -> PackedInt64Array:
	return _marker_ids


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


# One canvas pass for every marker, over the fog-composed texture.
func _draw() -> void:
	var area := size
	for i in _marker_ids.size():
		var at := _marker_uv[i] * area
		draw_rect(Rect2(at - Vector2.ONE * marker_size * 0.5, Vector2.ONE * marker_size), _marker_colors[i])
		if _marker_selected[i] == 1:
			draw_arc(at, marker_size, 0.0, TAU, 16, selection_color, 1.0)
