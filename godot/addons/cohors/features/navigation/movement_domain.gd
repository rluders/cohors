@tool
@icon("res://addons/cohors/icons/movement_domain.svg")
class_name MovementDomain
extends Resource
## MovementDomain (M11-01): a stable, registered identifier for one way of moving through the map
## (ground, water, air, ...) with explicit query semantics. A domain says which spatial dimension it
## serves; the navigation data behind it (grid, navmesh, obstacles, costs) is whatever backend a game
## binds to it in DomainNavigation, so two domains never share obstacles or costs by accident, and
## two compatible domains may share one backend on purpose. Nothing here is gameplay: no unit classes.

## The id of the domain every NavigationProfile selects by default (the pre-M11 behaviour).
const GROUND := &"ground"

## Stable identifier, e.g. &"ground", &"water", &"air". Saved data refers to it: never rename it.
@export var id: StringName = &"":
	set(value):
		id = value
		emit_changed()
## Shown in editors and logs; defaults to the id.
@export var display_name := "":
	set(value):
		display_name = value
		emit_changed()
## SpatialDimension.DIM_2D or DIM_3D the domain serves; 0 serves either (the default ground domain).
@export_enum("Any:0", "2D:2", "3D:3") var dimension: int = 0:
	set(value):
		dimension = value
		emit_changed()


static func make(domain_id: StringName, domain_dimension: int = 0) -> MovementDomain:
	var domain := MovementDomain.new()
	domain.id = domain_id
	domain.dimension = domain_dimension
	return domain


## True when a backend of `backend_dimension` can serve this domain.
func accepts_dimension(backend_dimension: int) -> bool:
	return dimension == 0 or dimension == backend_dimension


## True when both domains can be linked by a connector (their positions have the same type).
func is_compatible_with(other: MovementDomain) -> bool:
	return other != null and (dimension == 0 or other.dimension == 0 or dimension == other.dimension)


func get_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if id == &"":
		warnings.append("id must not be empty")
	if dimension != 0 and dimension != SpatialDimension.DIM_2D and dimension != SpatialDimension.DIM_3D:
		warnings.append("dimension must be 0, 2 or 3 (is %d)" % dimension)
	return warnings


func is_valid() -> bool:
	return get_warnings().is_empty()
