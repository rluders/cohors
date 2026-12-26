@tool
@icon("res://addons/cohors/icons/projectile_attack.svg")
extends AttackComponent
class_name ProjectileAttackComponent
## Ranged facade (M6-02): validates the target and cooldown through the shared C# rules, then spawns a
## projectile. Damage on arrival is M6-03's concern; this component applies none.

## Emitted with the projectile's ID after it is spawned in the simulation.
signal projectile_launched(projectile_id: int)

## The projectile data resource that defines the projectile's properties and behavior
@export var projectile : ProjectileData
## Where projectiles at targets picked by target acquisition (#339, `stance`) are spawned. Without it an
## acquired target is not fired at.
var projectile_simulation: ProjectileSimulationBridge


## Spawns a projectile from the owner toward `target_id` (an EntityId) in `simulation`. The component
## only spawns; hit resolution and damage belong to the simulation (M6-03). When `target` is given, it is
## validated (range, team, cooldown, line of fire when required) through the shared attack rules first, and the cooldown starts.
## A target handle must hold an entity (a unit or a building): its ID replaces `target_id`, so the validated
## entity is the one that is hit. A point handle is refused (`target_missing`) because a point cannot be damaged. A blast projectile
## (`ProjectileData.blast_radius`, #341) spares the owner's team. The projectile carries `target_layers` (#338),
## so a target that changes layer in flight (an aircraft taking off) is not damaged.
func launch(simulation: ProjectileSimulationBridge, target_id: int, target: AttackTarget = null) -> bool:
	if simulation == null or owner == null or projectile == null:
		return false
	# A downed owner (#455) fires nothing, with or without a target handle.
	if DownedComponent.is_entity_downed(owner):
		_fail("attacker_downed", target.get_target_entity() if target != null else null)
		return false
	if target != null:
		var reason := check_attack_target(target)
		if not reason.is_empty():
			_fail(reason, target.get_target_entity())
			return false
	if target != null:
		var entity := target.get_target_entity()
		if entity == null:
			_fail("target_missing", null)
			return false
		target_id = entity.entity_id
	var source: int = BaseComponent.entity_id_of(owner)
	var id: int = projectile.spawn(simulation, source, target_id, _start_position(), _team_of(owner), target_layers)
	if not EntityId.is_valid(id):
		return false
	if target != null:
		_bridge.start()
	projectile_launched.emit(id)
	return true


# Target acquisition (#339): the rules already accepted `target`; fire at it and start the cooldown.
func _attack_acquired(target: Node) -> void:
	if projectile_simulation != null and launch(projectile_simulation, BaseComponent.entity_id_of(target)):
		_bridge.start()


# Simulation space: x and z are the ground plane, y is height.
func _start_position() -> Vector3:
	if owner is Node3D:
		return (owner as Node3D).global_position
	if owner is Node2D:
		var p := (owner as Node2D).global_position
		return Vector3(p.x, 0.0, p.y)
	return Vector3.ZERO


func _get_configuration_warnings() -> PackedStringArray:
	var warnings : PackedStringArray = super()
	if projectile == null:
		warnings.append("projectile is empty: launch() fires nothing. Assign a ProjectileData resource.")
	return warnings
