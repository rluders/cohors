class_name NavigationBackendContract
extends RefCounted
## INavigationBackend (C-07, M2-01): the method set every navigation backend implements, in GDScript
## or in C# (Cohors.Navigation.NavigationBackend). It is a method-level contract, not a base
## script, so C# can implement it; the names are snake_case in both languages because GDScript calls
## C# methods by their declared names.
##
## Positions are Vector2 in 2D and Vector3 in 3D (Variant in signatures).
##
##   get_dimension() -> int                       SpatialDimension.DIM_2D or DIM_3D
##   prepare(profile, map: RID) -> bool           bind a map (an invalid RID for grid backends) and a
##                                                NavigationProfile; false when either is unusable
##   find_path(from, to) -> Packed*Array          the path in the dimension's native packed type
##                                                (PackedVector2Array / PackedVector3Array): the start
##                                                (snapped onto the map) first, the goal last; empty
##                                                when unprepared, mismatched, or unreachable; a path
##                                                longer than profile.max_path_points keeps its first
##                                                points (re-query to continue); never null
##   find_paths(queries: Array) -> Array          batch form: queries are [from, to] pairs, results
##                                                are paths in the same order; never null
##   next_path_position(from, to) -> Variant      first path point away from `from`, or `from` when
##                                                there is no path; never null
##   is_reachable(from, to) -> bool
##   get_revision() -> Variant                    opaque map/grid revision; compare with == only
##   clamp_moves(froms, tos) -> Packed*Array      batch walkability clamp (M3-02): per pair, tos[i]
##                                                when the straight step from froms[i] stays on
##                                                walkable ground; else the step slid along x only,
##                                                or along y/z only; else froms[i]. A start already off
##                                                walkable ground is not held. Sampled every half
##                                                cell_size; 3D results keep the y of tos. Empty when
##                                                unprepared or malformed; tos when the backend has no
##                                                walkability data yet
##
## Synchronous: every method answers immediately. find_paths is the batching seam: callers collect
## queries and submit them per tick (within profile.query_budget); nothing in the contract is called
## per entity per frame. clamp_moves is likewise one call per movement batch per tick.

const METHODS: Array[String] = [
	"get_dimension", "prepare", "find_path", "find_paths", "next_path_position", "is_reachable", "get_revision",
	"clamp_moves",
]


static func missing_methods(backend: Object) -> PackedStringArray:
	var missing := PackedStringArray()
	for method in METHODS:
		if backend == null or not backend.has_method(method):
			missing.append(method)
	return missing


static func implements(backend: Object) -> bool:
	return missing_methods(backend).is_empty()
