@tool
@icon("res://addons/cohors/icons/area_scatter_layer.svg")
class_name AreaScatterLayer
extends Resource
## One layer of an AreaScatter3D (#379): which meshes to scatter, how densely, how far apart, with
## what random yaw and scale, and where (a mask texture and a navigation filter).
##
## Every setting emits `changed`, so the AreaScatter3D that uses the layer regenerates.

## Which navigation cells the layer may use, read from the AreaScatter3D's navigation grid.
enum NavigationFilter {
	## Every cell (the grid is not read).
	ANY,
	## Only walkable cells inside the grid.
	WALKABLE,
	## Only blocked cells inside the grid.
	BLOCKED,
}

## The meshes of the layer; each instance picks one at random. Null entries are skipped.
@export var meshes: Array[Mesh] = []:
	set(value):
		meshes = value
		emit_changed()
## Candidate instances per square metre of the area, before masks, exclusions and spacing.
@export_range(0.0, 100.0, 0.001, "or_greater", "suffix:/m²") var density := 0.5:
	set(value):
		density = value
		emit_changed()
## The least distance in metres between two instances of this layer; 0 allows any distance.
@export_range(0.0, 100.0, 0.01, "or_greater", "suffix:m") var min_spacing := 0.0:
	set(value):
		min_spacing = value
		emit_changed()
## Each instance turns around its up axis by a random angle in [-random_yaw, random_yaw] degrees.
@export_range(0.0, 180.0, 0.1, "suffix:°") var random_yaw := 180.0:
	set(value):
		random_yaw = value
		emit_changed()
## Each instance gets a uniform scale in [x, y] (x is the minimum, y the maximum).
@export var random_scale := Vector2.ONE:
	set(value):
		random_scale = value
		emit_changed()
## Seed of every random value of the layer; the same seed and settings give the same instances.
@export var random_seed := 0:
	set(value):
		random_seed = value
		emit_changed()
@export var cast_shadows := true:
	set(value):
		cast_shadows = value
		emit_changed()

@export_group("Masks")
## A texture stretched over the area's bounds (a NoiseTexture2D, for example); an instance is kept
## only where the texture's red channel is at least mask_threshold. Null keeps every instance.
@export var mask_texture: Texture2D:
	set(value):
		if mask_texture != null and mask_texture.changed.is_connected(emit_changed):
			mask_texture.changed.disconnect(emit_changed)
		mask_texture = value
		if mask_texture != null:
			mask_texture.changed.connect(emit_changed)
		emit_changed()
@export_range(0.0, 1.0, 0.01) var mask_threshold := 0.5:
	set(value):
		mask_threshold = value
		emit_changed()
@export var navigation_filter := NavigationFilter.ANY:
	set(value):
		navigation_filter = value
		emit_changed()


## The non-null meshes, in order.
func valid_meshes() -> Array[Mesh]:
	var out: Array[Mesh] = []
	for mesh in meshes:
		if mesh != null:
			out.append(mesh)
	return out
