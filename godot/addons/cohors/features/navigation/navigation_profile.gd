@tool
@icon("res://addons/cohors/icons/navigation_profile.svg")
class_name NavigationProfile
extends Resource
## NavigationProfile (C-07, M2-01): the map assumptions a navigation backend works with. Save it as a
## .tres and share it between the backend, the grid (M2-03), and the bake (M2-04). Lengths are world
## units: metres in 3D, pixels in 2D. get_warnings() lists impossible settings; nothing here crashes.

enum DiagonalPolicy {
	## Four-neighbour movement only.
	NEVER,
	## Diagonal steps only when both adjacent orthogonal cells are walkable.
	NO_CORNER_CUTTING,
	## Diagonal steps whenever the diagonal cell is walkable.
	ALWAYS,
}

## The movement domain (M11-01) this profile's units move in: the id of a MovementDomain registered in
## the game's MovementDomainRegistry. The default is ground; queries on a profile never leave its domain
## except through a DomainConnector.
@export var domain: StringName = MovementDomain.GROUND:
	set(value):
		domain = value
		emit_changed()
## SpatialDimension.DIM_2D or SpatialDimension.DIM_3D.
@export_enum("2D:2", "3D:3") var dimension: int = SpatialDimension.DIM_3D:
	set(value):
		dimension = value
		emit_changed()
@export var agent_radius := 0.5:
	set(value):
		agent_radius = value
		emit_changed()
@export var agent_height := 2.0:
	set(value):
		agent_height = value
		emit_changed()
## Steepest walkable slope in degrees (3D only).
@export_range(0.0, 90.0, 0.1) var max_slope_degrees := 45.0:
	set(value):
		max_slope_degrees = value
		emit_changed()
## Grid cell edge length.
@export var cell_size := 1.0:
	set(value):
		cell_size = value
		emit_changed()
## Chunk edge length in cells.
@export var chunk_size := 32:
	set(value):
		chunk_size = value
		emit_changed()
## Terrain name -> traversal cost multiplier (> 0; 1 is normal).
@export var cost_multipliers: Dictionary = {}:
	set(value):
		cost_multipliers = value
		emit_changed()
@export var diagonal_policy: DiagonalPolicy = DiagonalPolicy.NO_CORNER_CUTTING:
	set(value):
		diagonal_policy = value
		emit_changed()
## Longest path a backend returns, in points; longer paths keep their first points (re-query).
@export var max_path_points := 256:
	set(value):
		max_path_points = value
		emit_changed()
## Path queries a backend may answer per simulation tick; the rest wait (batched callers).
@export var query_budget := 64:
	set(value):
		query_budget = value
		emit_changed()
## Seconds a cached path or flow field stays valid; 0 disables caching.
@export var cache_ttl_seconds := 2.0:
	set(value):
		cache_ttl_seconds = value
		emit_changed()


## Every impossible or contradictory setting, as readable messages; empty when the profile is usable.
func get_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if domain == &"":
		warnings.append("domain must not be empty")
	if dimension != SpatialDimension.DIM_2D and dimension != SpatialDimension.DIM_3D:
		warnings.append("dimension must be 2 or 3 (is %d)" % dimension)
	if cell_size <= 0.0:
		warnings.append("cell_size must be greater than 0 (is %s)" % cell_size)
	if agent_radius <= 0.0:
		warnings.append("agent_radius must be greater than 0 (is %s)" % agent_radius)
	elif cell_size > 0.0 and agent_radius > cell_size:
		warnings.append("agent_radius (%s) is larger than cell_size (%s): the agent cannot fit in a cell" % [agent_radius, cell_size])
	if dimension == SpatialDimension.DIM_3D and agent_height <= 0.0:
		warnings.append("agent_height must be greater than 0 in 3D (is %s)" % agent_height)
	if max_slope_degrees < 0.0 or max_slope_degrees > 90.0:
		warnings.append("max_slope_degrees must be within 0..90 (is %s)" % max_slope_degrees)
	if chunk_size < 1:
		warnings.append("chunk_size must be at least 1 cell (is %d)" % chunk_size)
	for terrain: Variant in cost_multipliers:
		var cost: Variant = cost_multipliers[terrain]
		if not (cost is float or cost is int) or cost <= 0:
			warnings.append("cost multiplier for '%s' must be a number greater than 0 (is %s)" % [terrain, cost])
	if max_path_points < 2:
		warnings.append("max_path_points must be at least 2 (is %d)" % max_path_points)
	if query_budget < 1:
		warnings.append("query_budget must be at least 1 (is %d)" % query_budget)
	if cache_ttl_seconds < 0.0:
		warnings.append("cache_ttl_seconds must not be negative (is %s)" % cache_ttl_seconds)
	return warnings


func is_valid() -> bool:
	return get_warnings().is_empty()
