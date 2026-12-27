extends Node
## Cover positions demo (#452): a squad looks for positions in cover with CoverBridge. Low walls (top 0.8) hide a
## crouched body (cover height 0.6) and let a unit fire over them (fire height 1.2); a tall block hides everything.
## Every unit submits one search; the bridge runs BUDGET searches per tick, claims the best cell for each unit (no two
## units share one), and every CHECK_INTERVAL ticks each unit re-checks its claim. A unit whose claim stops protecting
## (a threat on its flank, a destroyed wall) releases it and searches again. Walking is the demo's own AStarGrid2D.
## The same logical scene runs in 2D (x,y) and 3D (x,z).
##
## Left click: move the flank threat. Right click: destroy or rebuild a wall cell.

const WIDTH := 24
const HEIGHT := 16
const LOW_WALL_TOP := 0.8
const LOW_WALLS := [
	Vector2i(12, 3), Vector2i(12, 4), Vector2i(12, 5),
	Vector2i(12, 10), Vector2i(12, 11), Vector2i(12, 12),
	Vector2i(9, 7), Vector2i(9, 8),
	Vector2i(13, 5), Vector2i(14, 5),
]
## Blocked without authored occlusion: a wall of unknown height, full cover from every height.
const TALL_BLOCK := [Vector2i(6, 12), Vector2i(7, 12), Vector2i(6, 13), Vector2i(7, 13)]
const UNIT_STARTS := [
	Vector2(2.5, 6.5), Vector2(2.5, 8.5), Vector2(3.5, 7.5), Vector2(3.5, 9.5), Vector2(4.5, 6.5), Vector2(4.5, 8.5),
]
const MAIN_THREAT := Vector2(21.5, 8.5)
const THREAT_HEIGHT := 1.2
const COVER_HEIGHT := 0.6
const FIRE_HEIGHT := 1.2
const UNIT_RADIUS := 0.3
const SEARCH_RADIUS := 12.0
const WEAPON_RANGE := 14.0
## How far exposure may rise before a unit gives up its claim. The demo's own choice.
const MAX_EXPOSURE := 0.25
const BUDGET := 2
const CHECK_INTERVAL := 20
const SPEED := 0.12

@export_enum("2D:2", "3D:3") var dimension := 2

var bridge := CoverBridge.new()
var flank_threat := Vector2(20.5, 1.5)
var units: Array[int] = []
## Per unit: ground position, path (Array of Vector2), exposure of the claim at the last check.
var positions := {}
var exposures := {}
var _paths := {}
var _walls := {}
var _astar := AStarGrid2D.new()
var _tick := 0
var _label := Label.new()
var _unit_nodes := {}
var _wall_nodes := {}
var _threat_nodes: Array[Node] = []


func _ready() -> void:
	bridge.configure(WIDTH, HEIGHT, 1.0, Vector2.ZERO)
	_astar.region = Rect2i(0, 0, WIDTH, HEIGHT)
	_astar.cell_size = Vector2.ONE
	_astar.offset = Vector2(0.5, 0.5)
	_astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_astar.update()
	for cell: Vector2i in LOW_WALLS:
		_walls[cell] = LOW_WALL_TOP
	for cell: Vector2i in TALL_BLOCK:
		_walls[cell] = -1.0
	for cell: Vector2i in _walls:
		_apply_wall(cell, true)
	bridge.commit()
	_build_view()
	for i in UNIT_STARTS.size():
		var id := 0x0000000100000000 | (i + 1)
		units.append(id)
		positions[id] = UNIT_STARTS[i]
		exposures[id] = 1.0
		_paths[id] = []
		_unit_nodes[id] = _marker(UNIT_STARTS[i], Color(0.3, 0.7, 1.0), COVER_HEIGHT * 2.0, 0.6)
		bridge.submit(_request(id))
	var layer := CanvasLayer.new()
	layer.add_child(_label)
	add_child(layer)
	_refresh()


func _physics_process(_delta: float) -> void:
	step()


## One demo tick: run the budgeted searches, walk, and re-check claims. Public for tests.
func step() -> void:
	_tick += 1
	for item: Dictionary in bridge.process(_threats(), _heights(), BUDGET):
		var id: int = item["entity"]
		if item["claimed"]:
			var goal: Vector2i = item["candidate"]["cell"]
			exposures[id] = item["candidate"]["exposure"]
			_paths[id] = _path(id, goal)
	for id: int in units:
		_walk(id)
	if _tick % CHECK_INTERVAL == 0:
		for id: int in units:
			if bridge.get_claim(id).is_empty():
				continue
			var check: Dictionary = bridge.check_claim(id, _threats(), _heights(), MAX_EXPOSURE)
			exposures[id] = check["exposure"]
			if not check["protects"]:
				# Flanked or the wall is gone: give the cell up and look again from here.
				bridge.release(id)
				bridge.submit(_request(id))
	_refresh()


func set_flank_threat(point: Vector2) -> void:
	flank_threat = point
	_place(_threat_nodes[1], point, THREAT_HEIGHT)


## Destroys a wall cell, or rebuilds it as a low wall. Returns whether the cell now holds a wall.
func toggle_wall(cell: Vector2i) -> bool:
	if _walls.has(cell):
		_apply_wall(cell, false)
		_walls.erase(cell)
		_wall_nodes[cell].queue_free()
		_wall_nodes.erase(cell)
	else:
		if bridge.get_claimant(cell) != 0:
			return false
		_walls[cell] = LOW_WALL_TOP
		_apply_wall(cell, true)
		_wall_nodes[cell] = _marker(Vector2(cell) + Vector2(0.5, 0.5), Color(0.8, 0.7, 0.3), LOW_WALL_TOP, 0.95)
	bridge.commit()
	return _walls.has(cell)


func _apply_wall(cell: Vector2i, present: bool) -> void:
	bridge.set_blocked(cell, present)
	_astar.set_point_solid(cell, present)
	if present and _walls[cell] >= 0.0:
		bridge.set_occluder(cell, _walls[cell])
	else:
		bridge.clear_occluder(cell)


func _request(id: int) -> Dictionary:
	return {
		"entity": id, "position": positions[id], "radius": SEARCH_RADIUS,
		"cover_height": COVER_HEIGHT, "fire_height": FIRE_HEIGHT, "unit_radius": UNIT_RADIUS,
		"target": MAIN_THREAT, "target_height": THREAT_HEIGHT, "weapon_range": WEAPON_RANGE,
		"exposure_weight": 10.0, "walk_weight": 0.2,
	}


func _threats() -> PackedVector2Array:
	return PackedVector2Array([MAIN_THREAT, flank_threat])


func _heights() -> PackedFloat32Array:
	return PackedFloat32Array([THREAT_HEIGHT, THREAT_HEIGHT])


func _path(id: int, goal: Vector2i) -> Array:
	var from := Vector2i(positions[id].floor())
	var points := _astar.get_point_path(from, goal)
	var path: Array = []
	for p in points:
		path.append(p)
	return path


func _walk(id: int) -> void:
	var path: Array = _paths[id]
	if path.is_empty():
		return
	var position: Vector2 = positions[id]
	var next: Vector2 = path[0]
	if position.distance_to(next) <= SPEED:
		position = next
		path.pop_front()
	else:
		position += (next - position).normalized() * SPEED
	positions[id] = position
	_place(_unit_nodes[id], position, COVER_HEIGHT * 2.0)


func _build_view() -> void:
	if dimension == 2:
		var camera := Camera2D.new()
		camera.position = Vector2(WIDTH, HEIGHT) * 0.5
		camera.zoom = Vector2(32, 32)
		add_child(camera)
	else:
		var camera := Camera3D.new()
		add_child(camera)
		camera.look_at_from_position(Vector3(WIDTH * 0.5, 20, HEIGHT * 0.5 + 12), Vector3(WIDTH * 0.5, 0, HEIGHT * 0.5))
		var light := DirectionalLight3D.new()
		add_child(light)
		light.rotation_degrees = Vector3(-60, 20, 0)
	for cell: Vector2i in _walls:
		var tall: bool = _walls[cell] < 0.0
		_wall_nodes[cell] = _marker(Vector2(cell) + Vector2(0.5, 0.5),
			Color(0.5, 0.3, 0.2) if tall else Color(0.8, 0.7, 0.3), 2.5 if tall else LOW_WALL_TOP, 0.95)
	_threat_nodes.append(_marker(MAIN_THREAT, Color(1.0, 0.25, 0.25), THREAT_HEIGHT, 0.7))
	_threat_nodes.append(_marker(flank_threat, Color(1.0, 0.5, 0.2), THREAT_HEIGHT, 0.7))


func _marker(plane: Vector2, color: Color, height: float, size: float) -> Node:
	var node: Node
	if dimension == 2:
		var rect := ColorRect.new()
		rect.color = color
		rect.size = Vector2.ONE * size
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		node = rect
	else:
		var mesh := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(size, maxf(height, 0.1), size)
		mesh.mesh = box
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		mesh.material_override = material
		node = mesh
	add_child(node)
	_place(node, plane, height)
	return node


func _place(node: Node, plane: Vector2, height: float) -> void:
	if node is ColorRect:
		node.position = plane - node.size * 0.5
	elif node is MeshInstance3D:
		node.position = Vector3(plane.x, maxf(height, 0.1) * 0.5, plane.y)


func _refresh() -> void:
	var lines: Array[String] = [
		"Left click: move the flank threat. Right click: destroy/rebuild a wall. Searches queued: %d" % bridge.get_pending_count()]
	for id: int in units:
		var claim: Dictionary = bridge.get_claim(id)
		var held: bool = not claim.is_empty() and exposures[id] <= MAX_EXPOSURE
		var color := Color(0.3, 0.9, 0.4) if held else Color(0.3, 0.7, 1.0)
		if dimension == 2:
			_unit_nodes[id].color = color
		else:
			_unit_nodes[id].material_override.albedo_color = color
		lines.append("unit %d: %s exposure=%.2f" % [
			id & 0xffffffff, str(claim["cell"]) if not claim.is_empty() else "searching", exposures[id]])
	_label.text = "\n".join(lines)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.pressed):
		return
	var world: Variant = Picking.for_viewport(get_viewport()).screen_to_world(event.position)
	if world == null:
		return
	var point: Vector2 = Vector2(world.x, world.z) if world is Vector3 else world
	if point.x < 0.0 or point.y < 0.0 or point.x >= WIDTH or point.y >= HEIGHT:
		return
	if event.button_index == MOUSE_BUTTON_LEFT:
		set_flank_threat(Vector2(point.floor()) + Vector2(0.5, 0.5))
	elif event.button_index == MOUSE_BUTTON_RIGHT:
		toggle_wall(Vector2i(point.floor()))
