extends Node
## One unit of the combat demo (M6-08). The node meets the minimal entity contract (`entity_id`, `team`
## and a `Components` child, see docs/components.md), so a DamageableComponent sits on it in 2D and in
## 3D alike. It holds the unit's orders and attack profile and does no combat arithmetic: health,
## death and the attack cooldown come back from DamageableComponent and AttackBridge.

var entity_id := EntityId.INVALID
var team := 0
## The unit's kind, an entry id of the demo's Catalog; the selection panel (#413) names it with it.
var kind := &""
## Ground-plane position in world units; `visual` follows it.
var pos := Vector2.ZERO
## The move order's destination.
var goal := Vector2.ZERO
## The attack order's target, or EntityId.INVALID.
var target := EntityId.INVALID
var mobile := true
## Target extent (#380, TargetExtents): a radius for units (0 here: a point) and a footprint rectangle for the
## target building. Attacks and acquisition measure range to its nearest point.
var target_radius := 0.0
var target_size := Vector2.ZERO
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
## The unit's absorption layer (#378), or null. The demo ticks it with the fixed step.
var shield: ShieldComponent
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
	# The SelectionManager selects entities with a SelectableComponent (#413).
	var selectable := SelectableComponent.new()
	selectable.root_entity = self
	components.add_child(selectable)


## Gives the unit an energy shield (#378): a ShieldComponent next to the DamageableComponent. Call before the
## unit enters the tree.
func add_shield(max_shield: int, regeneration: float, delay: float, armor_class: StringName) -> void:
	shield = ShieldComponent.new()
	shield.max_shield = max_shield
	shield.regeneration_per_second = regeneration
	shield.regeneration_delay = delay
	shield.armor_class = armor_class
	shield.auto_step = false
	get_node(^"Components").add_child(shield)
	shield.owner = self


func is_alive() -> bool:
	return health.is_alive()


func is_ranged() -> bool:
	return projectile != null
