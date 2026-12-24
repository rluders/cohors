extends Node
## One unit of the combat demo (M6-08). The node meets the minimal entity contract (`entity_id`, `team`
## and a `Components` child, see docs/components.md), so a DamageableComponent sits on it in 2D and in
## 3D alike. It holds the unit's orders and attack profile and does no combat arithmetic: health,
## death and the attack cooldown come back from DamageableComponent and AttackBridge.

var entity_id := EntityId.INVALID
var team := 0
## Ground-plane position in world units; `visual` follows it.
var pos := Vector2.ZERO
## The move order's destination.
var goal := Vector2.ZERO
## The attack order's target, or EntityId.INVALID.
var target := EntityId.INVALID
var mobile := true
## UnitStances.Stance of a unit without orders, driven by the demo's TargetAcquisitionBridge (#339); -1 for
## order-driven units.
var stance := -1
## The acquisition bridge's last decision for this unit: target, UnitStances.Action and where to move.
var auto_target := EntityId.INVALID
var auto_action := UnitStances.Action.IDLE
var auto_move := Vector2.ZERO
var attack := AttackBridge.new()
## Damage type of this unit's melee strikes (#337); projectiles carry their own in ProjectileData.
var damage_type := &""
## Fired instead of a melee strike when set.
var projectile: ProjectileData
## What the unit leaves when it is destroyed (BattlefieldMarks2D / BattlefieldMarks3D, #377).
var debris_profile: DebrisProfile
var health: DamageableComponent
var visual: Node


## Builds the entity before it enters the tree, so the component's owner is set when it becomes ready.
func setup(id: int, unit_team: int, start: Vector2, max_health: int, channel: EventChannel,
		damage_types: DamageTypeMatrixResource = null, armor_class := &"") -> void:
	entity_id = id
	team = unit_team
	pos = start
	goal = start
	name = "Unit%d" % EntityId.index_of(id)
	var components := Node.new()
	components.name = "Components"
	add_child(components)
	health = DamageableComponent.new()
	health.max_health = max_health
	health.is_repairable = false
	health.event_channel = channel
	health.damage_types = damage_types
	health.armor_class = armor_class
	components.add_child(health)
	health.owner = self


func is_alive() -> bool:
	return health.is_alive()


func is_ranged() -> bool:
	return projectile != null
