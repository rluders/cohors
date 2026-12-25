@icon("res://addons/cohors/icons/projectile_data.svg")
class_name ProjectileData
extends Resource
## Data that defines a projectile (C-16, M6-03). Instant, travelling, and arcing projectiles are values
## of this resource, not classes. It holds no scene: the visual is a presentation concern (see
## ProjectilePresenter) and never owns damage.

enum Motion { INSTANT = 0, TRAVELLING = 1, ARCING = 2 }
## How a blast's damage drops from its centre to its edge (#341).
enum BlastFalloff { NONE = 0, LINEAR = 1, CURVE = 2 }

@export var motion: Motion = Motion.TRAVELLING
## Units per second: along the 3D path for TRAVELLING, along the ground plane for ARCING (ignored by INSTANT).
@export_range(0.0, 1000.0, 0.1, "or_greater") var speed: float = 12.0
## The projectile hits when its path comes within this 3D distance of the target (height included).
@export_range(0.0, 100.0, 0.05, "or_greater") var hit_radius: float = 0.5
## Seconds before an unresolved projectile times out; 0 means never.
@export_range(0.0, 600.0, 0.1, "or_greater") var lifetime: float = 5.0
## Raw damage handed to the damage sink on a hit.
@export var damage: int = 10
## Damage type handed to the damage sink with every hit (#337); empty is untyped.
@export var damage_type: StringName = &""
## Peak height of an ARCING projectile above the line from launch to target. Simulated: the shell hits only
## where its arc comes down on the target.
@export_range(0.0, 100.0, 0.1, "or_greater") var arc_height: float = 0.0

@export_group("Blast")
## Splash radius on impact (#341): above 0, the hit applies `damage` as area damage around the impact point
## (the target's position, height included) instead of to the target alone. Needs `ProjectileSimulationBridge.set_area_damage`.
@export_range(0.0, 100.0, 0.05, "or_greater") var blast_radius: float = 0.0
## How the blast's damage drops with the distance from the impact; LINEAR reaches 0 at the edge.
@export var blast_falloff: BlastFalloff = BlastFalloff.NONE
## CURVE multipliers, evenly spaced from the centre (first) to the edge (last), linearly interpolated.
@export var blast_curve: PackedFloat32Array = PackedFloat32Array()
## The blast also hits the source's own team (friendly fire). Off: enemies only.
@export var blast_friendly_fire: bool = false
## The target layers the blast damages; every layer by default.
@export_flags("Ground:1", "Water:2", "Air:4", "Structure:8") var blast_target_layers: int = TargetLayers.ALL
## The most targets one blast hits, nearest first; 0 is unlimited.
@export_range(0, 1000, 1, "or_greater") var blast_max_targets: int = 0


## Spawns this projectile in `simulation`. Returns its ID, or EntityId.INVALID for an invalid target.
## `source_team` is the team a blast spares (unless `blast_friendly_fire`); -1 for none. `target_layers` is the
## weapon's TargetLayers mask (#338): a target on another layer ends the flight as "target_layer", undamaged.
func spawn(simulation: ProjectileSimulationBridge, source: int, target: int, start: Vector3,
		source_team: int = -1, target_layers: int = TargetLayers.ALL) -> int:
	if blast_radius > 0.0:
		return simulation.spawn_blast(source, source_team, target, start, motion, speed, hit_radius, lifetime, damage,
			arc_height, damage_type, blast_area(), target_layers)
	return simulation.spawn_typed(source, target, start, motion, speed, hit_radius, lifetime, damage, arc_height,
		damage_type, target_layers)


## The blast as an `AreaDamageBridge` area dictionary.
func blast_area() -> Dictionary:
	return {
		"radius": blast_radius,
		"falloff": ["none", "linear", "curve"][blast_falloff],
		"curve": blast_curve,
		"teams": "all" if blast_friendly_fire else "enemies",
		"target_layers": blast_target_layers,
		"max_targets": blast_max_targets,
	}
