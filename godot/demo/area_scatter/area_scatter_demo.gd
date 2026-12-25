extends Node3D
## AreaScatter3D demo (#379): grass, bushes and rocks scattered over an 80 x 80 m map with MultiMesh.
## The script builds a navigation grid with two blocked ridges (rocks go only there, bushes only on
## walkable cells) and regenerates the cover, timing it. Left click places a building and clears the
## cover under it with AreaScatter3D.clear_area().

const GRID_RESOURCE := "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"
const RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"
const MAP_SIZE := 80
const BUILDING_SIZE := 6.0
## The blocked ridges on the world XZ plane, in metres.
const RIDGES: Array[Rect2] = [Rect2(-30, -12, 24, 4), Rect2(8, 6, 4, 26)]

var _runtime: Node
var _generation_ms := 0.0
var _buildings := 0
# Set once the first regeneration is done; a click before it would place a building whose footprint
# the cover is then generated over.
var _initialized := false

@onready var _scatter: AreaScatter3D = $Cover
@onready var _camera: Camera3D = $Camera3D
@onready var _info: Label = $HUD/Info


func _ready() -> void:
	var cells := MAP_SIZE * MAP_SIZE
	var cost := PackedInt32Array()
	cost.resize(cells)
	cost.fill(100)
	var elevation := PackedFloat32Array()
	elevation.resize(cells)
	var blocked := PackedByteArray()
	blocked.resize(cells)
	var origin := Vector2.ONE * -MAP_SIZE * 0.5
	for y in MAP_SIZE:
		for x in MAP_SIZE:
			var centre := origin + Vector2(x + 0.5, y + 0.5)
			for ridge in RIDGES:
				if ridge.has_point(centre):
					blocked[y * MAP_SIZE + x] = 1
	var grid: Resource = load(GRID_RESOURCE).new()
	grid.set_cells(MAP_SIZE, MAP_SIZE, 1.0, 16, origin, cost, elevation, blocked)
	_runtime = load(RUNTIME).new()
	_runtime.name = "NavigationGrid"
	_runtime.set("Grid", grid)
	add_child(_runtime)
	for ridge in RIDGES:
		_add_box(ridge, 0.05, Color(0.35, 0.3, 0.25))
	_scatter.navigation_runtime_path = _scatter.get_path_to(_runtime)
	_scatter.generated.connect(func(_count: int, _capped: bool) -> void: _update_info())
	# The grass mask is a NoiseTexture2D, generated on a thread: time a generation that includes it.
	var mask := (_scatter.layers[0] as AreaScatterLayer).mask_texture
	if mask != null and mask.get_image() == null:
		await mask.changed
	var start := Time.get_ticks_usec()
	_scatter.regenerate()
	_generation_ms = (Time.get_ticks_usec() - start) / 1000.0
	_initialized = true
	_update_info()


func _unhandled_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if not _initialized or click == null or not click.pressed or click.button_index != MOUSE_BUTTON_LEFT:
		return
	var from := _camera.project_ray_origin(click.position)
	var hit: Variant = Plane.PLANE_XZ.intersects_ray(from, _camera.project_ray_normal(click.position))
	if hit != null:
		place_building(Vector2((hit as Vector3).x, (hit as Vector3).z))


## Places a BUILDING_SIZE square building centred on a world XZ point and clears the cover under
## it; returns how many instances were removed.
func place_building(point: Vector2) -> int:
	var rect := Rect2(point - Vector2.ONE * BUILDING_SIZE * 0.5, Vector2.ONE * BUILDING_SIZE)
	var removed := _scatter.clear_area(rect)
	_add_box(rect, 3.0, Color(0.6, 0.62, 0.7))
	_buildings += 1
	_update_info()
	return removed


func _add_box(rect: Rect2, height: float, color: Color) -> void:
	var box := BoxMesh.new()
	box.size = Vector3(rect.size.x, height, rect.size.y)
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	box.material = material
	var mesh := MeshInstance3D.new()
	mesh.mesh = box
	var centre := rect.get_center()
	mesh.position = Vector3(centre.x, height * 0.5, centre.y)
	add_child(mesh)


func _update_info() -> void:
	_info.text = "%d instances in %d MultiMeshInstance3D nodes (generated in %.0f ms)\n%d buildings: left click places one and clears the cover under it" % [
		_scatter.instance_count(), _scatter.generated_nodes().size(), _generation_ms, _buildings]
