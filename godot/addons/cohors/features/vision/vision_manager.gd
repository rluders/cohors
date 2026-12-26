@tool
@icon("res://addons/cohors/icons/vision_manager.svg")
extends BaseManager
class_name VisionManager
## Drives fog and visibility for the entities of a registry from a VisionGrid (C-15): uploads the fog texture
## only when the observing team's vision changes, hides enemy nodes, and emits the E-07 batches as signals and
## channel events.

const DEFAULT_SIZE : Vector2i = Vector2i(100, 100)

const VISION_GRID_SCRIPT := "res://addons/cohors/dotnet/Vision/VisionGrid.cs"

## E-07 (M5-03): one batch per tick and team, never one per cell or viewer. `batch` is the entry
## VisionGrid.compute() returned: team, revealed, hidden (cell indices y * width + x), newly_explored.
signal vision_changed(batch: Dictionary)
## E-07: tracked entities (EntityIds) that entered `team`'s sight this tick.
signal entity_revealed(team: int, ids: PackedInt64Array)
## E-07: tracked entities (EntityIds) that left `team`'s sight this tick.
signal entity_hidden(team: int, ids: PackedInt64Array)

@export_category("Fog Values")

## Fog texture value (0..255) of cells the observing team explored but does not see now. Visible cells
## are 255 and unexplored cells 0; the fog overlay draws 1 - value / 255 of its color, so the default
## (64, a quarter) covers explored ground with 75 % fog.
@export_range(0, 255, 1) var explored_alpha : int = 64:
	set(value):
		explored_alpha = clampi(value, 0, 255)
		_fog_dirty = true

## Optional ground mesh; when set, its size is the fog size.
@export var map_mesh_node : MeshInstance3D:
	set(value):
		map_mesh_node = value
		if map_mesh_node:
			if map_mesh_node.mesh:
				fog_size = value.mesh.size
## Size of the generated fog
@export var fog_size : Vector2i = DEFAULT_SIZE:
	set(value):
		fog_size = value
	get:
		if map_mesh_node:
			if map_mesh_node.mesh:
				return map_mesh_node.mesh.size
		return fog_size

@export_category("Vision Backend")
## The team whose sight the fog shows and whose enemies are hidden. Units of this team are always shown.
@export var observing_team : int = 0:
	set(value):
		observing_team = value
		if _grid != null:
			_resync_observer()
## How many teams the backend tracks; entity teams outside 0..team_count-1 neither see nor are seen.
@export_range(1, 64, 1) var team_count : int = 2
## Side of one visibility cell in world units. The fog texture has one texel per cell.
@export_range(0.25, 16.0, 0.25, "suffix:m") var grid_cell_size : float = 1.0
## Opt-in 2.5D height-aware line of sight (M8-07). Off: elevation never affects visibility (the flat
## 2D rule, unchanged). On: ground elevation, occluder bits and occluder tops read from `environment` can
## block or permit sight; without an `environment`, the cells given to set_blocked_cells() occlude on flat
## ground up to their `top_height` (or `default_blocker_height`) once one of them has a height. With neither,
## vision stays flat and the manager warns once. See docs/vision.md "Height-aware line of sight".
@export var height_aware : bool = false:
	set(value):
		height_aware = value
		if _grid != null:
			_apply_height_policy()
## Height above its ground at which a blocked cell with no explicit occluder top occludes (world units).
## Finite on purpose: missing height data is never an infinite wall.
@export_range(0.0, 1000.0, 0.1, "suffix:m") var default_blocker_height : float = 2.0:
	set(value):
		default_blocker_height = value
		if _grid != null and height_aware:
			_apply_height_policy()
## Height above ground at which an ordinary cell is looked at (world units).
@export_range(-100.0, 100.0, 0.1, "suffix:m") var cell_sample_height : float = 0.0:
	set(value):
		cell_sample_height = value
		if _grid != null and height_aware:
			_apply_height_policy()
## The shared environment geometry (an EnvironmentGeometryRuntime, M8-10) the height-aware policy reads.
## Its committed snapshot is pinned once per backend step; its grid must match `fog_size` / `grid_cell_size`.
@export var environment : Node:
	set(value):
		environment = value
		if _grid != null:
			_bind_environment()
## Default eye offset of a viewer above its own height (world units); read only when `height_aware`. A viewer's eye
## is at its height (a 3D unit's global y or a simulation unit's snapshot height, never below its cell's ground;
## a 2D node stands on the ground) plus its `vision_eye_offset` when it has one, else this value.
@export_range(0.0, 100.0, 0.1, "suffix:m") var viewer_eye_height : float = 1.6
## How far a viewer's or target's height may drift inside the same cell before visibility is recomputed (world
## units); 0 recomputes on any change. Read only when `height_aware`.
@export_range(0.0, 10.0, 0.05, "suffix:m") var height_band : float = 0.25:
	set(value):
		height_band = maxf(value, 0.0)
		if _grid != null and height_aware:
			_apply_height_policy()
## Where E-07 events go as GameEvents (vision_changed, entity_revealed, entity_hidden); optional.
@export var events : EventChannel
## Step the backend in _physics_process. Turn it off to drive step_backend() yourself (tests, a fixed-tick world).
@export var auto_step : bool = true
## Optional simulation (C-12): its units are viewers of `simulation_team` with `simulation_sight_range`.
var simulation : SimulationFacade
var simulation_team : int = 0
var simulation_sight_range : float = 2.0
## A ContainmentBridge, optional (M9-02): entities inside a container neither see nor are seen; they leave
## the backend like despawned entities and come back when they exit.
var containment : RefCounted
## A TeamMemoryBridge, optional (#454): when set, each step at its update interval hands it every tracked entity
## with a team, after the vision compute, so each team remembers the enemies it saw. An entity's kind is its
## `memory_kind` (int, 0 without one); a BuildingEntity, or an entity with `memory_permanent` true, is never
## forgotten by expiry. Configure it with this manager's team_count.
var team_memory : RefCounted

@export_category("Debug Values")
## Reveals the whole fog: every texel of the fog texture reads visible. Vision itself is unchanged.
@export var reveal_fog : bool = false:
	set(value):
		reveal_fog = value
		_fog_dirty = true
		if is_node_ready():
			_paint_fog()

# Backend state. No per-unit nodes: one fog texture and one VisionGrid for any unit count.
var _grid : RefCounted
var _registry : EntityRegistry
var _tick : int = 0
var _fog_dirty : bool = true
var _own_ids : Dictionary = {}      # id -> true, tracked entities of observing_team last tick
var _blocked : Dictionary = {}      # Vector2i -> top height (NAN: none), wall cells kept across a reconfigure
var _viewer_ids : Dictionary = {}   # id -> true, viewers pushed last tick
var _target_ids : Dictionary = {}   # id -> true, targets pushed last tick
# Viewers pushed last tick as packed arrays; get_viewers() builds dictionaries only when asked.
var _info_ids := PackedInt64Array()
var _info_teams := PackedInt32Array()
var _info_pos := PackedVector2Array()
var _info_radii := PackedFloat32Array()
var _info_facings := PackedVector2Array()
var _info_cones := PackedFloat32Array()
var _visible_ids : Dictionary = {}  # id -> true, tracked entities visible to observing_team
# The fog: one L8 image (one texel per cell) and the texture it is uploaded to. The texture object never
# changes, so the fog overlay and the minimap bind it once; it is re-uploaded only when the fog changes.
var _fog_image : Image
var _fog_texture := ImageTexture.new()
var _fog_uploads : int = 0
var _height_data_warnings : int = 0 # how often the no-height-data warning was pushed: at most once
# What team_memory gets this step (filled only when it is due).
var _memory_due := false
var _mem_ids := PackedInt64Array()
var _mem_teams := PackedInt32Array()
var _mem_kinds := PackedInt32Array()
var _mem_pos := PackedVector2Array()
var _mem_permanent := PackedByteArray()
# Timed reveals (#446): handle -> {team, position, height, radius, line_of_sight, eye, entity, ticks_left}.
var _reveals : Dictionary = {}
var _next_reveal : int = 1

func _ready() -> void:
	if not Engine.is_editor_hint():
		if not _setup_backend():
			push_warning("VisionManager: the C# vision backend is not available (no .NET build); vision is off")
	if _fog_dirty:
		_paint_fog() # without the backend the fog stays fully fogged (or revealed)


func _physics_process(_delta : float) -> void:
	if not Engine.is_editor_hint():
		if auto_step:
			step_backend()
	else:
		update_configuration_warnings()
		if map_mesh_node: # If there is a map mesh, then update in editor the size
			if map_mesh_node.mesh:
				fog_size = map_mesh_node.mesh.size


func reveal() -> void:
	reveal_fog = true


func resize(map_size: Vector2) -> void:
	fog_size = Vector2i(map_size)
	_fog_dirty = true
	if _grid != null:
		_configure_grid()
	elif is_node_ready():
		_paint_fog()


func get_visible_units() -> Array[Node3D]:
	var seen : Array[Node3D] = []
	if _grid == null:
		return seen
	for id in _target_ids:
		if not _visible_ids.has(id) and not _is_own(id):
			continue
		var node := _resolve(id) as UnitEntity
		if node != null:
			seen.append(node)
	return seen


## The fog texture (L8, one texel per cell, texel (0, 0) at the world origin): 255 where the observing team
## sees the cell now, `explored_alpha` where it explored it, 0 elsewhere. Always the same object; it is
## re-uploaded in place only on the frames the fog changes. The fog overlay and the minimap sample it.
func get_fog_image_texture() -> ImageTexture:
	return _fog_texture


## The fog image behind get_fog_image_texture() (L8, one pixel per cell). Null before the first paint.
func get_fog_image() -> Image:
	return _fog_image


## How many times the fog texture was uploaded to the GPU. It grows only when the fog changes.
func get_fog_upload_count() -> int:
	return _fog_uploads


func _get_configuration_warnings() -> PackedStringArray:
	var warnings : Array[String] = []
	if fog_size == DEFAULT_SIZE:
		warnings.append("Fog of war size is default size")
	if height_aware and environment == null:
		warnings.append("height_aware is on but environment is empty: vision stays flat unless environment is set "
			+ "at run time or set_blocked_cells() is given a top_height")
	return PackedStringArray(warnings)


# ---------------------------------------------------------------------------------------------
# Backend (M5-03)
# ---------------------------------------------------------------------------------------------

## The VisionGrid behind the fog (C-15), or null when the C# backend could not load.
func get_vision_grid() -> RefCounted:
	return _grid


## True when `id` is tracked and currently visible to observing_team (the team's own units always are).
func is_entity_visible(id : int) -> bool:
	if _grid == null:
		return false
	if _target_ids.has(id) and _is_own(id):
		return true # the observing team's own units are always shown
	return _grid.is_entity_visible(observing_team, id)


# ---------------------------------------------------------------------------------------------
# Timed reveals (#446)
# ---------------------------------------------------------------------------------------------

## Shows the cells within `radius` world units of `center` to `team` for the next `ticks` vision steps (calls of
## step_backend(), one per physics tick while `auto_step` is on). `center` is a world position: a Vector3 (its x, z on
## the plane, y as its height) or a Vector2. The reveal sees through blockers and over heights unless `line_of_sight`
## is set; then it sees like a viewer whose eye is `viewer_eye_height` above `center`. Cells become explored. A reveal
## is no entity: nothing is registered or drawn for it and it emits no event of its own; fog, minimap,
## is_entity_visible() and target acquisition see what it shows. Returns a handle for extend_reveal() and
## cancel_reveal(), or 0 when nothing was revealed (no backend, a team out of range, a bad radius or ticks below 1).
func reveal_area(team : int, center : Variant, radius : float, ticks : int, line_of_sight : bool = false) -> int:
	if not (center is Vector2 or center is Vector3):
		push_error("VisionManager.reveal_area: center must be a Vector3 or a Vector2")
		return 0
	var plane : Vector2 = Vector2(center.x, center.z) if center is Vector3 else center
	var height : float = center.y if center is Vector3 else NAN
	return _add_reveal(team, plane, height, radius, ticks, line_of_sight, EntityId.INVALID)


## Shows the entity `entity_id` to `team` for the next `ticks` vision steps, and the cells within `radius` world units
## of it: the reveal follows the entity and ends when it is gone (freed, unregistered or a dead simulation unit). With a
## radius of 0 the entity alone is visible, not its cell. `line_of_sight` as in reveal_area(), with the eye
## `viewer_eye_height` above the entity. Two reveals of one entity are independent: it stays visible until both end.
## Returns a handle, or 0 when nothing was revealed (also for an entity that is not live).
func reveal_entity(team : int, entity_id : int, radius : float, ticks : int, line_of_sight : bool = false) -> int:
	if not _target_ids.has(entity_id) and _resolve(entity_id) == null:
		push_error("VisionManager.reveal_entity: %d is not a live entity" % entity_id)
		return 0
	return _add_reveal(team, Vector2.ZERO, NAN, radius, ticks, line_of_sight, entity_id)


## Adds `ticks` (at least 1) vision steps to the running reveal `handle`; false when it is not running.
func extend_reveal(handle : int, ticks : int) -> bool:
	if not _reveals.has(handle) or ticks < 1:
		return false
	_reveals[handle]["ticks_left"] += ticks
	return true


## Ends the reveal `handle` now: what only it showed is hidden on the next vision step. False when it is not running.
func cancel_reveal(handle : int) -> bool:
	if not _reveals.has(handle):
		return false
	_reveals.erase(handle)
	_grid.remove_reveal(handle)
	return true


## The vision steps the reveal `handle` still runs for, counting the next one; 0 when it is not running.
func get_reveal_ticks_left(handle : int) -> int:
	return int(_reveals[handle]["ticks_left"]) if _reveals.has(handle) else 0


func _add_reveal(team : int, position : Vector2, height : float, radius : float, ticks : int, line_of_sight : bool,
		entity_id : int) -> int:
	if _grid == null:
		return 0
	if team < 0 or team >= team_count or not is_finite(radius) or radius < 0.0 or ticks < 1:
		push_error("VisionManager: a reveal needs a team in 0..team_count-1, a finite radius >= 0 and ticks >= 1")
		return 0
	var reveal := {"team": team, "position": position, "height": height, "radius": radius,
		"line_of_sight": line_of_sight, "eye": viewer_eye_height, "entity": entity_id, "ticks_left": ticks}
	if not _push_reveal(_next_reveal, reveal):
		push_error("VisionManager: the vision backend rejected the reveal (a non-finite center?)")
		return 0
	_reveals[_next_reveal] = reveal
	_next_reveal += 1
	return _next_reveal - 1


func _push_reveal(handle : int, reveal : Dictionary) -> bool:
	return _grid.set_reveal(handle, reveal["team"], reveal["position"], reveal["height"], reveal["radius"],
		reveal["line_of_sight"], reveal["eye"], reveal["entity"])


# An entity reveal ends with its entity: no longer tracked this step and no longer live in the registry (a contained
# entity is still live; its reveal shows nothing until it comes out).
func _end_orphan_reveals() -> void:
	for handle in _reveals.keys():
		var entity : int = _reveals[handle]["entity"]
		if EntityId.is_valid(entity) and not _target_ids.has(entity) and _resolve(entity) == null:
			cancel_reveal(handle)


# One vision step has passed: reveals that ran their last step end, so the next step hides what only they showed.
func _age_reveals() -> void:
	for handle in _reveals.keys():
		_reveals[handle]["ticks_left"] -= 1
		if _reveals[handle]["ticks_left"] <= 0:
			cancel_reveal(handle)


## Marks cells (Vector2i) as sight blockers, or clears them. Walls are not read from navigation data;
## the demo or game passes its blocked cells here. `top_height` (world units, Y) is how high the blockers
## occlude when `height_aware` runs without an `environment` (the ground is at 0 there); NAN (the default)
## uses `default_blocker_height`. Re-blocking a cell replaces its height; clearing it drops it. While an
## `environment` is set, its occluders and tops win and these heights are not read.
func set_blocked_cells(cells : Array[Vector2i], blocked : bool = true, top_height : float = NAN) -> int:
	if _grid == null:
		return 0
	if is_inf(top_height):
		push_error("VisionManager.set_blocked_cells: top_height must be finite, or NAN for default_blocker_height")
		return 0
	var points := PackedVector2Array()
	for cell in cells:
		points.append(Vector2(cell))
	_fog_dirty = true
	for cell in cells:
		if blocked:
			_blocked[cell] = top_height
		else:
			_blocked.erase(cell)
	return _grid.set_blocked_height(points, blocked, top_height)


## Debug: why can (or can't) a viewer in `viewer_cell` at `eye_height` see `target_cell`? Returns the
## VisionGrid.trace_ray() Dictionary (samples, first_blocker). Empty without the backend.
func trace_ray(viewer_cell : Vector2i, eye_height : float, target_cell : Vector2i) -> Dictionary:
	if _grid == null:
		return {}
	return _grid.trace_ray(viewer_cell, eye_height, target_cell)


func _bind_environment() -> void:
	if not _grid.set_environment(environment):
		push_warning("VisionManager: the environment geometry does not fit the vision grid; height-aware vision stays flat")
	_fog_dirty = true


func _apply_height_policy() -> void:
	if height_aware:
		_grid.enable_height_aware(default_blocker_height, cell_sample_height, height_band)
	else:
		_grid.disable_height_aware()
	_fog_dirty = true


## The viewers pushed on the last update (id, team, plane position, radius in world units, facing,
## cone_angle), for the vision overlay. Empty without the backend.
func get_viewers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in _info_ids.size():
		out.append({"id": _info_ids[i], "team": _info_teams[i], "position": _info_pos[i],
			"radius": _info_radii[i], "facing": _info_facings[i], "cone_angle": _info_cones[i]})
	return out


## The number of backend updates so far; the overlay redraws when it changes.
func get_tick() -> int:
	return _tick


## One vision step: feeds the backend, computes the tick's batch and repaints the fog when it changed. Runs in
## _physics_process while `auto_step` is on; turn `auto_step` off and call it from your own fixed tick instead.
func step_backend() -> void:
	_step_backend()


func _setup_backend() -> bool:
	var script : Script = load(VISION_GRID_SCRIPT) if ResourceLoader.exists(VISION_GRID_SCRIPT) else null
	if script == null or not script.can_instantiate():
		return false
	_grid = script.new()
	if _configure_grid():
		return true
	_grid = null # roll back so no stale backend state is left
	return false


func _grid_size() -> Vector2i:
	var size := Vector2(fog_size) / grid_cell_size
	return Vector2i(maxi(1, ceili(size.x)), maxi(1, ceili(size.y)))


func _configure_grid() -> bool:
	var size := _grid_size()
	if not _grid.configure(size.x, size.y, grid_cell_size, Vector2.ZERO, team_count):
		return false
	_viewer_ids.clear()
	_target_ids.clear()
	_visible_ids.clear()
	_own_ids.clear()
	if not _blocked.is_empty():
		var walls := {} # top height -> cells; NAN keys never compare equal, so they get their own list
		var plain := PackedVector2Array()
		for cell in _blocked:
			var top : float = _blocked[cell]
			if is_nan(top):
				plain.append(Vector2(cell))
			else:
				if not walls.has(top):
					walls[top] = PackedVector2Array()
				walls[top].append(Vector2(cell))
		_grid.set_blocked(plain, true)
		for top in walls:
			_grid.set_blocked_height(walls[top], true, top)
	for handle in _reveals:
		_push_reveal(handle, _reveals[handle])
	_bind_environment()
	if height_aware:
		_apply_height_policy()
	_fog_dirty = true
	return true


# Height-aware vision with no height data is flat: say so once, on the first update in that state (#421), so
# a game may still set `environment` after _ready.
func _warn_without_height_data() -> void:
	if _height_data_warnings > 0 or not height_aware or environment != null or _grid.is_height_aware():
		return
	_height_data_warnings += 1
	push_warning("VisionManager: height_aware is on but there is no height data, so vision stays flat. Set "
		+ "`environment` (an EnvironmentGeometryRuntime), or pass a top_height to set_blocked_cells(cells, true, top_height).")


func _resolve(id : int) -> Object:
	if _registry == null or not is_instance_valid(_registry):
		_registry = EntityRegistry.find_for(self)
	return _registry.resolve(id) if _registry != null else null


func _step_backend() -> void:
	if _grid == null:
		return
	_tick += 1
	_warn_without_height_data()
	_feed_backend()
	if not _reveals.is_empty():
		_end_orphan_reveals()
	var batch : Dictionary = _grid.compute(_tick)
	# Memory first: visibility is computed, and a death that a vision-event handler reports during
	# _apply_batch then stays reported instead of being restored from this tick's observations.
	if _memory_due:
		team_memory.update(_tick, _grid, _mem_ids, _mem_teams, _mem_kinds, _mem_pos, _mem_permanent)
	_apply_batch(batch)
	if not _reveals.is_empty():
		_age_reveals()
	if _fog_dirty:
		_paint_fog()


# Pushes every live entity to the backend in two batches: viewers (units with a sight range that are
# revealing) and targets (every entity, so enemies can be hidden and revealed). Entities come from the
# registry, simulation units from the facade.
func _feed_backend() -> void:
	if _registry == null or not is_instance_valid(_registry):
		_registry = EntityRegistry.find_for(self)
	var v_ids := PackedInt64Array()
	var v_teams := PackedInt32Array()
	var v_pos := PackedVector2Array()
	var v_radii := PackedFloat32Array()
	var v_facings := PackedVector2Array()
	var v_cones := PackedFloat32Array()
	var v_heights := PackedFloat32Array()
	var v_eyes := PackedFloat32Array()
	var t_ids := PackedInt64Array()
	var t_pos := PackedVector2Array()
	var t_heights := PackedFloat32Array()
	var own_now := {}
	var contained := _contained_ids()
	_memory_due = team_memory != null and team_memory.is_due(_tick)
	if _memory_due:
		_mem_ids = PackedInt64Array()
		_mem_teams = PackedInt32Array()
		_mem_kinds = PackedInt32Array()
		_mem_pos = PackedVector2Array()
		_mem_permanent = PackedByteArray()
	if _registry != null:
		for id in _registry.live_ids():
			var entity := _registry.resolve(id) as Node
			if entity == null or not entity.is_inside_tree() or contained.has(id):
				continue
			var team = entity.get("team")
			if team != null and (int(team) < 0 or int(team) >= team_count):
				continue # outside 0..team_count-1: neither sees nor is seen
			var pos := _plane_position(entity)
			var height := _height_of(entity)
			t_ids.append(id)
			t_pos.append(pos)
			t_heights.append(height)
			if _memory_due and team != null:
				var kind = entity.get("memory_kind")
				_mem_ids.append(id)
				_mem_teams.append(int(team))
				_mem_kinds.append(int(kind) if kind != null else 0)
				_mem_pos.append(pos)
				_mem_permanent.append(1 if entity is BuildingEntity or entity.get("memory_permanent") == true else 0)
			if team != null and int(team) == observing_team:
				own_now[id] = true
				if not _own_ids.has(id):
					_set_node_visible(id, true) # became ours (viewer or not): shown without a visibility event
			var sight = entity.get("sight_range")
			if sight == null or entity.get("is_active") == false:
				continue
			if entity.has_method("is_revealing") and not entity.is_revealing():
				continue
			if not DownedComponent.counts(entity):
				continue # down and not counting (#455): seen, but sees nothing
			v_ids.append(id)
			v_teams.append(int(team))
			v_pos.append(pos)
			v_radii.append(float(sight))
			# Optional facing cone: entities may expose `vision_facing` (plane Vector2) and
			# `vision_cone_angle` (full angle, radians); without them the viewer sees all around.
			var facing = entity.get("vision_facing")
			var cone = entity.get("vision_cone_angle")
			v_facings.append(facing if facing is Vector2 else Vector2.ZERO)
			v_cones.append(float(cone) if cone != null else 0.0)
			# Optional per-unit eye offset above the unit's height (`vision_eye_offset`, world units).
			var eye = entity.get("vision_eye_offset")
			v_heights.append(height)
			v_eyes.append(float(eye) if eye != null else viewer_eye_height)
	if simulation != null and simulation_team >= 0 and simulation_team < team_count:
		var snapshot := simulation.get_snapshot()
		var ids : PackedInt64Array = snapshot.get_ids()
		var positions : PackedVector2Array = snapshot.get_positions()
		var heights : PackedFloat32Array = snapshot.get_heights()
		for i in ids.size():
			if contained.has(ids[i]):
				continue
			t_ids.append(ids[i])
			t_pos.append(positions[i])
			# Snapshot height (#350): the surface for ground and water units, the altitude for air units.
			var sim_height : float = heights[i] if i < heights.size() else NAN
			t_heights.append(sim_height)
			if _memory_due:
				_mem_ids.append(ids[i])
				_mem_teams.append(simulation_team)
				_mem_kinds.append(0)
				_mem_pos.append(positions[i])
				_mem_permanent.append(0)
			v_ids.append(ids[i])
			v_teams.append(simulation_team)
			v_pos.append(positions[i])
			v_radii.append(simulation_sight_range)
			v_facings.append(Vector2.ZERO)
			v_cones.append(0.0)
			v_heights.append(sim_height)
			v_eyes.append(viewer_eye_height)
	for id in _own_ids:
		if not own_now.has(id) and t_ids.has(id):
			_set_node_visible(id, _visible_ids.has(id)) # no longer ours: back to what the backend says
	_own_ids = own_now
	_drop_vanished(_viewer_ids, v_ids, false)
	_drop_vanished(_target_ids, t_ids, true)
	if height_aware:
		_grid.update_viewers_3d(v_ids, v_teams, v_pos, v_radii, v_facings, v_cones, v_heights, v_eyes)
	else:
		_grid.update_viewers_cone(v_ids, v_teams, v_pos, v_radii, v_facings, v_cones)
	_info_ids = v_ids
	_info_teams = v_teams
	_info_pos = v_pos
	_info_radii = v_radii
	_info_facings = v_facings
	_info_cones = v_cones
	if height_aware:
		_grid.update_targets_3d(t_ids, t_pos, t_heights)
	else:
		_grid.update_targets(t_ids, t_pos)


# The entities inside a container this tick, fetched in one boundary call.
func _contained_ids() -> Dictionary:
	var contained := {}
	if containment != null:
		for id in containment.get_contained():
			contained[id] = true
	return contained


# Removes what was pushed last tick and is gone now.
func _drop_vanished(previous : Dictionary, current : PackedInt64Array, targets : bool) -> void:
	var now := {}
	for id in current:
		now[id] = true
	var gone := PackedInt64Array()
	for id in previous:
		if not now.has(id):
			gone.append(id)
	if not gone.is_empty():
		if targets:
			_grid.remove_targets(gone)
			for id in gone:
				_visible_ids.erase(id)
		else:
			_grid.remove_viewers(gone)
	if targets:
		# A new enemy starts hidden; the backend reveals it in this tick's batch if it is in sight.
		for id in current:
			if not previous.has(id):
				_set_node_visible(id, false)
	previous.clear()
	previous.merge(now)


func _is_own(id : int) -> bool:
	var node := _resolve(id)
	return node != null and node.get("team") != null and int(node.get("team")) == observing_team


func _plane_position(node : Node) -> Vector2:
	if node is Node3D:
		var p : Vector3 = node.global_position
		return Vector2(p.x, p.z)
	if node is Node2D:
		return node.global_position
	return Vector2.INF


# A unit's own absolute height: a 3D node's global y; NAN (on the ground of its cell) in 2D.
func _height_of(node : Node) -> float:
	if node is Node3D:
		return node.global_position.y
	return NAN


func _set_node_visible(id : int, shown : bool) -> void:
	var node := _resolve(id) as Node
	if node != null and (node is Node3D or node is Node2D):
		node.visible = shown or _is_own(id) # own units are always shown


func _apply_batch(batch : Dictionary) -> void:
	for change in batch["vision_changed"]:
		vision_changed.emit(change)
		_emit_event(GameEvents.VISION_CHANGED, {
			"tick": _tick, "team": change["team"], "revealed": change["revealed"],
			"hidden": change["hidden"], "newly_explored": change["newly_explored"]})
		if int(change["team"]) == observing_team:
			_fog_dirty = true
	for row in batch["entity_revealed"]:
		var ids : PackedInt64Array = row["ids"]
		entity_revealed.emit(row["team"], ids)
		_emit_event(GameEvents.ENTITY_REVEALED, {"tick": _tick, "team": row["team"], "entities": Array(ids)})
		if int(row["team"]) == observing_team:
			for id in ids:
				_visible_ids[id] = true
				_set_node_visible(id, true)
	for row in batch["entity_hidden"]:
		var ids : PackedInt64Array = row["ids"]
		entity_hidden.emit(row["team"], ids)
		_emit_event(GameEvents.ENTITY_HIDDEN, {"tick": _tick, "team": row["team"], "entities": Array(ids)})
		if int(row["team"]) == observing_team:
			for id in ids:
				_visible_ids.erase(id)
				_set_node_visible(id, false)


# observing_team changed: rebuild what depends on it from the new team's backend state (explored
# cells and walls stay in the backend).
func _resync_observer() -> void:
	_visible_ids.clear()
	_own_ids.clear()
	for id in _target_ids:
		var seen : bool = _grid.is_entity_visible(observing_team, id)
		if seen:
			_visible_ids[id] = true
		_set_node_visible(id, seen)
	_fog_dirty = true


func _emit_event(event_name : StringName, payload : Dictionary) -> void:
	if events != null:
		events.emit(GameEvent.create(event_name, EntityId.INVALID, EntityId.INVALID, null, payload))


# Rebuilds the fog image from the backend state in one boundary call (255 visible, explored_alpha explored,
# 0 unexplored) and uploads it. Runs only when the fog is dirty: a vision change of the observing team,
# new walls, a new team or grid, or reveal_fog. Same size: an in-place update(); new size: set_image().
func _paint_fog() -> void:
	_fog_dirty = false
	var size := _grid_size()
	var pixels := PackedByteArray()
	if reveal_fog:
		pixels.resize(size.x * size.y)
		pixels.fill(255)
	elif _grid != null:
		pixels = _grid.get_fog_pixels(observing_team, 255, explored_alpha)
	else:
		pixels.resize(size.x * size.y) # no backend: all fog
	if _fog_image != null and _fog_image.get_size() == size:
		_fog_image.set_data(size.x, size.y, false, Image.FORMAT_L8, pixels)
		_fog_texture.update(_fog_image)
	else:
		_fog_image = Image.create_from_data(size.x, size.y, false, Image.FORMAT_L8, pixels)
		_fog_texture.set_image(_fog_image)
	_fog_uploads += 1
