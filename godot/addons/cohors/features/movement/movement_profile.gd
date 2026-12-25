@tool
@icon("res://addons/cohors/icons/movement_profile.svg")
class_name MovementProfile
extends Resource
## MovementProfile (C-09, M3-01): the steering configuration as data. Save it as a .tres and bind it to
## a movement backend (addons/cohors/dotnet/Movement/MovementBackend.cs) with prepare(). Lengths are
## world units (metres in 3D, pixels in 2D), speeds units per second, acceleration units per second
## squared. The defaults are 3D scale; a 2D profile scales them to pixels. get_warnings() lists
## impossible settings; nothing here crashes.

## steering_backend values (M3-05): where MovementBackend computes desired velocities.
const STEERING_AUTO := 0
const STEERING_MANAGED := 1
const STEERING_NATIVE := 2

## Every configuration property, in SteeringConfig order; the last six must not be negative.
const FIELDS: Array[String] = [
	"max_speed", "max_acceleration", "arrival_radius", "arrival_tolerance", "waypoint_tolerance", "agent_radius",
	"separation_radius", "separation_weight", "avoidance_lookahead", "avoidance_weight",
]

## Speed cap for the desired velocity and the integrated velocity.
@export var max_speed := 5.0:
	set(value):
		max_speed = value
		emit_changed()
## Largest velocity change per second in the integration step.
@export var max_acceleration := 20.0:
	set(value):
		max_acceleration = value
		emit_changed()
## Arrive slows down linearly inside this distance of the final point.
@export var arrival_radius := 2.0:
	set(value):
		arrival_radius = value
		emit_changed()
## Arrive stops (desired velocity zero) within this distance of the final point.
@export var arrival_tolerance := 0.1:
	set(value):
		arrival_tolerance = value
		emit_changed()
## A path cursor moves past an intermediate point within this distance.
@export var waypoint_tolerance := 0.5:
	set(value):
		waypoint_tolerance = value
		emit_changed()
## The agent's own radius, added to obstacle radii by avoidance.
@export var agent_radius := 0.5:
	set(value):
		agent_radius = value
		emit_changed()
## Neighbours closer than this push the agent away; 0 disables separation.
@export var separation_radius := 1.5:
	set(value):
		separation_radius = value
		emit_changed()
@export var separation_weight := 1.0:
	set(value):
		separation_weight = value
		emit_changed()
## How far ahead avoidance looks for a blocking obstacle (beyond the combined radius).
@export var avoidance_lookahead := 3.0:
	set(value):
		avoidance_lookahead = value
		emit_changed()
@export var avoidance_weight := 1.0:
	set(value):
		avoidance_weight = value
		emit_changed()
## Where desired velocities are computed (M3-05): Managed runs the C# stages, Native the C++ kernels of
## the cohors_native extension (same stages, same order, one call per batch), Auto native when the
## extension is loaded. Integration always runs in C#. Native without the extension fails prepare().
@export_enum("Auto:0", "Managed:1", "Native:2") var steering_backend: int = STEERING_AUTO:
	set(value):
		steering_backend = value
		emit_changed()

@export_group("Entity timers (M3-02)")
## Stuck prevention: ticks of speed history to compare; 0 disables it. Read by UnitMover, not by the
## C# stages.
@export_range(0, 120, 1, "or_greater") var stuck_window_ticks := 10:
	set(value):
		stuck_window_ticks = value
		emit_changed()
## A moving unit is stuck when its summed speed over the window is below this fraction of the speed
## its target stage asked for over the same ticks (max_speed while seeking, less while arriving).
@export_range(0.0, 1.0, 0.05) var stuck_speed_fraction := 0.3:
	set(value):
		stuck_speed_fraction = value
		emit_changed()
## Ticks of forced side-stepping once stuck.
@export_range(0, 120, 1, "or_greater") var stuck_side_ticks := 15:
	set(value):
		stuck_side_ticks = value
		emit_changed()
## Facing smoothing: the facing is the mean of the last N movement directions; 1 or 0 disables it.
@export_range(0, 120, 1, "or_greater") var facing_smoothing_ticks := 10:
	set(value):
		facing_smoothing_ticks = value
		emit_changed()
## Slower units count as standing still: their facing is left unchanged and they are not moving
## passively.
@export var rest_speed := 0.01:
	set(value):
		rest_speed = value
		emit_changed()


static var _shared_default: MovementProfile


## One default profile shared by every unit without its own, so they batch together.
static func shared_default() -> MovementProfile:
	if _shared_default == null:
		_shared_default = MovementProfile.new()
	return _shared_default


## Every impossible or contradictory setting, as readable messages; empty when the profile is usable.
## A NaN or infinite value is reported once as not finite (as SteeringConfig.Validate() does in C#).
func get_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	for property: String in FIELDS:
		var value: float = get(property)
		if not is_finite(value):
			warnings.append("%s must be a finite number (is %s)" % [property, value])
	if is_finite(max_speed) and max_speed <= 0.0:
		warnings.append("max_speed must be greater than 0 (is %s)" % max_speed)
	if is_finite(max_acceleration) and max_acceleration <= 0.0:
		warnings.append("max_acceleration must be greater than 0 (is %s)" % max_acceleration)
	if is_finite(arrival_tolerance) and arrival_tolerance < 0.0:
		warnings.append("arrival_tolerance must not be negative (is %s)" % arrival_tolerance)
	if is_finite(arrival_radius) and is_finite(arrival_tolerance) and arrival_radius < arrival_tolerance:
		warnings.append("arrival_radius (%s) must be at least arrival_tolerance (%s)" % [arrival_radius, arrival_tolerance])
	for property: String in FIELDS.slice(4):
		var value: float = get(property)
		if is_finite(value) and value < 0.0:
			warnings.append("%s must not be negative (is %s)" % [property, value])
	for property: String in ["stuck_window_ticks", "stuck_side_ticks", "facing_smoothing_ticks"]:
		if get(property) < 0:
			warnings.append("%s must not be negative (is %s)" % [property, get(property)])
	if not is_finite(stuck_speed_fraction) or stuck_speed_fraction < 0.0:
		warnings.append("stuck_speed_fraction must be a finite number of at least 0 (is %s)" % stuck_speed_fraction)
	if not is_finite(rest_speed) or rest_speed < 0.0:
		warnings.append("rest_speed must be a finite number of at least 0 (is %s)" % rest_speed)
	if steering_backend < STEERING_AUTO or steering_backend > STEERING_NATIVE:
		warnings.append("steering_backend must be 0 (auto), 1 (managed) or 2 (native) (is %s)" % steering_backend)
	return warnings


func is_valid() -> bool:
	return get_warnings().is_empty()
