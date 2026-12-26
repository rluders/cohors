@tool
@icon("res://addons/cohors/icons/fog_of_war.svg")
extends MeshInstance3D
class_name FogOfWarManager
## Shows the VisionManager's fog on a mesh: a full-screen shader samples the fog texture at each pixel's world
## position, rebuilt from the depth buffer, and fades the fog out past the map edge. Instance fog_of_war.tscn.

@export var vision_manager : VisionManager:
	set(value):
		_vision_manager = value
		if _vision_manager:
			_apply_fog_texture_from_vision_manager()
	get:
		return _vision_manager

# Private backing field
var _vision_manager : VisionManager

@export_category("Fog Values")

## Color of the generated fog
@export var fog_color : Color :
	set(value):
		if material_override:
			material_override.set_shader_parameter("color", value)
	get:
		if material_override:
			return material_override.get_shader_parameter("color")
		return Color.BLACK

## Controls the size of the fade-out effect at the edges of the visible area, creating a smooth transition between visible and fog areas.
@export var outer_margin_for_fade_out : float :
	set(value):
		if material_override:
			material_override.set_shader_parameter("outer_margin_for_fade_out", value)
	get:
		if material_override:
			return material_override.get_shader_parameter("outer_margin_for_fade_out")
		return 0.0

@export_category("Debug Values")
## Shows small texture of the fog
@export var debug_texture_view : bool = false:
	set(value):
		if material_override:
			material_override.set_shader_parameter("debug_texture_view", value)
	get:
		if material_override:
			return material_override.get_shader_parameter("debug_texture_view")
		return false

## Controls the size of the debug texture view when enabled
@export_range(0, 1) var debug_texture_view_size : float = 0.2:
	set(value):
		if material_override:
			material_override.set_shader_parameter("debug_texture_view_size", value)
	get:
		if material_override:
			return material_override.get_shader_parameter("debug_texture_view_size")
		return 0.2

# Private backing field to store the texture
var _fog_texture : Texture2D
## The fog texture the shader samples: VisionManager.get_fog_image_texture(), one texel per vision cell.
var fog_texture : Texture2D:
	set(value):
		_fog_texture = value # Store in backing field
		if material_override: # Check if material exists
			material_override.set_shader_parameter("world_visibility_texture", value)
	get:
		return _fog_texture # Return from backing field


func _ready() -> void:
	if vision_manager:
		_apply_fog_texture_from_vision_manager()
	else:
		push_warning("FogOfWarManager: 'vision_manager' is not assigned – fog texture cannot be applied.")

## The scene tree warnings (#398): the VisionManager the fog comes from.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if vision_manager == null:
		warnings.append("vision_manager is empty: no fog is drawn. Assign the world's VisionManager.")
	return warnings


# The texture object never changes (the manager re-uploads it in place), so it is bound once.
func _apply_fog_texture_from_vision_manager() -> void:
	if _vision_manager == null:
		return
	fog_texture = _vision_manager.get_fog_image_texture()
	if material_override:
		material_override.set_shader_parameter("world_units_per_texel", _vision_manager.grid_cell_size)
