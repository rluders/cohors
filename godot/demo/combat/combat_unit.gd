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
## `func(command: String, target: Variant)`: where the CommandManager's orders for this unit go (#415).
var on_command: Callable

var _pick_shape: Node # the pick body's CollisionShape2D / CollisionShape3D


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


## A collider under the visual, so a click picks the unit (CommandManager: right-click attack, ability targeting).
## `size` is the visual's side: pixels in 2D, world units in 3D.
func add_pick_body(dimension: int, size: float) -> void:
	var body: Node
	if dimension == 3:
		body = StaticBody3D.new()
		var shape_3d := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(size, size, size)
		shape_3d.shape = box
		body.add_child(shape_3d)
	else:
		body = StaticBody2D.new()
		var shape_2d := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = Vector2(size, size)
		shape_2d.shape = rect
		body.add_child(shape_2d)
	visual.add_child(body)
	_pick_shape = body.get_child(0)


## The unit fell: clicks no longer pick it (the CommandManager would aim at the wreck).
func disable_pick_body() -> void:
	if _pick_shape != null:
		_pick_shape.set_deferred(&"disabled", true)


## The CommandManager's call for an order (#415): handed to `on_command`.
func _on_command_issued(command: String, order_target: Variant, _context: Dictionary) -> void:
	if on_command.is_valid():
		on_command.call(command, order_target)


func is_alive() -> bool:
	return health.is_alive()


func is_ranged() -> bool:
	return projectile != null
