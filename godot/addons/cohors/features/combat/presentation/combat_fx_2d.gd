@tool
@icon("res://addons/cohors/icons/combat_fx.svg")
class_name CombatFx2D
extends Node2D
## The lighter 2D counterpart of CombatFx3D: pooled, fog-aware muzzle flashes, hitscan tracers, impact
## sparks, destruction bursts and damage smoke, with no light. Pure presentation; pools, events and fog
## live in CombatFxCore. A simulation position (x, height, z) is drawn at local (x, z), so place this
## node under the same transform as your entities (or a scaled root that maps world units to pixels,
## then set `effect_scale` to 1). With a VisionManager, positions must be in its plane: leave this
## node untransformed.
##
## Custom scenes (#376): set a kind's scene (`muzzle_scene` ... `smoke_scene`) to use a game's own effect
## for it; empty keeps the built-in look. The root must be a Node2D, authored at the size of one world unit;
## another root is reported once and the kind keeps its built-in look. Each slot instantiates the scene
## once, when the pools are built (never during play), under a holder placed at the effect and scaled by
## `effect_scale`. A new slot is idle: its particle nodes are stopped before it enters the tree, and it
## stays hidden until it is first played. Playing calls the root's `play()` when it has one, otherwise
## restarts every particle node (CPU or GPU) in the scene; stopping calls `stop()`, otherwise ends their
## emission. A tracer scene is modelled one unit long along X and centred on the origin: it is placed
## between the two ends, faces the target and is stretched to the distance. Set `durations` when a scene
## runs longer than the built-in effect.

## E-04 channel: DAMAGE_APPLIED plays impacts (and smoke), ENTITY_DESTROYED a destruction burst.
@export var combat_channel: EventChannel
## Optional: effects at cells the local team does not see are hidden; its own effects always show.
@export var vision: VisionManager
## Optional: resolves the EntityIds of events to entity nodes (or set `core.resolve`).
@export var registry: EntityRegistry
## The team whose effects always show when no `vision` is set.
@export var local_team := 0
## Preallocated emitters per burst kind (muzzle, tracer, impact, destruction); the oldest is reused.
@export_range(1, 512, 1) var max_bursts := 48
## Preallocated damage smoke emitters; the oldest is reused.
@export_range(0, 256, 1) var max_smoke := 16
## Smoke plays on entities below this fraction of their max health.
@export_range(0.0, 1.0, 0.01) var smoke_threshold := 0.35
## Size of the effects in local units per world unit (24 for a 24 px/unit map drawn unscaled).
@export_range(0.01, 1000.0, 0.01, "or_greater") var effect_scale := 1.0

@export_group("Custom scenes")
## Replaces the muzzle flash; empty keeps the built-in one. Root: Node2D (see the class description).
@export var muzzle_scene: PackedScene
## Replaces the hitscan tracer: one unit long along X, centred on the origin, stretched to the distance.
@export var tracer_scene: PackedScene
## Replaces the impact sparks.
@export var impact_scene: PackedScene
## Replaces the destruction burst.
@export var destruction_scene: PackedScene
## Replaces the looping damage smoke; it should emit until stopped.
@export var smoke_scene: PackedScene
## Seconds a slot of each burst kind (muzzle, tracer, impact, destruction) stays busy: raise one when a
## custom scene runs longer than the built-in effect.
@export var durations: Array[float] = CombatFxCore.DURATIONS.duplicate()
@export_group("")

var core: CombatFxCore

# kind -> Array of the node per slot (CPUParticles2D, Line2D for tracers, or the holder of a custom scene).
var _nodes: Array[Array] = []
# kind -> Array of the root of each slot's custom scene, and of its particle nodes; empty for built-in kinds.
var _roots: Array[Array] = []
var _particles: Array[Array] = []
# Kinds whose scene had a wrong root: reported once, then built in.
var _wrong_root := {}
# The soft round texture every particle emitter shares.
var _soft_disc: GradientTexture2D


func _ready() -> void:
	if NodeWarnings.idle_in_editor(self):
		return
	core = CombatFxCore.new(self)
	core.max_bursts = max_bursts
	core.max_smoke = max_smoke
	core.smoke_threshold = smoke_threshold
	core.local_team = local_team
	core.registry = registry
	core.durations = durations
	_soft_disc = CombatFxCore.soft_disc()
	for kind in CombatFxCore.Kind.size():
		_nodes.append([])
		_roots.append([])
		_particles.append([])
	core.make_pools()
	core.vision = vision
	if combat_channel != null:
		core.bind_channel(combat_channel)


## The scene tree warnings (#398): the combat channel this node listens on.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	NodeWarnings.add(warnings, NodeWarnings.missing_channel(combat_channel, "combat_channel", &"combat", "no impact, destruction burst or smoke plays"))
	NodeWarnings.add(warnings, NodeWarnings.channel_domain_problem(combat_channel, "combat_channel", &"combat"))
	return warnings


## Quick fix (#398): assign the combat channel another node of the scene uses.
func get_configuration_fixes() -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	NodeWarnings.add_fix(fixes, NodeWarnings.assign_channel_fix(self, &"combat_channel", &"combat"))
	return fixes


func _process(delta: float) -> void:
	core.advance(delta)


func _exit_tree() -> void:
	if core != null:
		core.release()


## An attack fired (see CombatFxCore.on_attack).
func on_attack(attacker_id: int, target_id: int, hitscan: bool) -> void:
	core.on_attack(attacker_id, target_id, hitscan)


## Plays effects for an AttackComponent's attacks (see CombatFxCore.watch).
func watch(component: AttackComponent) -> void:
	core.watch(component)


## Plays miss puffs for a ProjectilePresenter's effects.
func bind_projectiles(presenter: ProjectilePresenter) -> void:
	core.bind_projectiles(presenter)


## The custom scene of `kind` (a CombatFxCore.Kind), or null for the built-in look.
func scene_of(kind: int) -> PackedScene:
	return [muzzle_scene, tracer_scene, impact_scene, destruction_scene, smoke_scene][kind]


# --- CombatFxCore view --------------------------------------------------------------------------

func _fx_make(kind: int, index: int) -> void:
	var node: Node2D
	var root := _custom(kind)
	if root != null:
		node = Node2D.new()
		node.visible = false
		node.scale = Vector2.ONE * effect_scale
		var particles := CombatFxCore.particles_in(root)
		CombatFxCore.stop_particles(particles)
		node.add_child(root)
		_roots[kind].append(root)
		_particles[kind].append(particles)
	elif kind == CombatFxCore.Kind.TRACER:
		var line := Line2D.new()
		line.points = PackedVector2Array([Vector2.ZERO, Vector2.ZERO])
		line.width = 0.06 * effect_scale
		line.default_color = Color(1.0, 0.9, 0.5)
		line.visible = false
		node = line
	else:
		node = _emitter(kind)
	node.name = "%s%d" % [CombatFxCore.Kind.keys()[kind].capitalize(), index]
	add_child(node)
	_nodes[kind].append(node)


func _fx_play(kind: int, index: int, at: Vector3, to: Vector3) -> void:
	if _is_custom(kind):
		var holder: Node2D = _nodes[kind][index]
		var from := Vector2(at.x, at.z)
		if kind == CombatFxCore.Kind.TRACER:
			var span := Vector2(to.x, to.z) - from
			holder.transform = Transform2D(span.angle(), Vector2(maxf(span.length(), 0.001), effect_scale), 0.0,
					from + span * 0.5)
		else:
			holder.position = from
		CombatFxCore.play_scene(_roots[kind][index], _particles[kind][index])
		return
	if kind == CombatFxCore.Kind.TRACER:
		var line: Line2D = _nodes[kind][index]
		line.set_point_position(0, Vector2(at.x, at.z))
		line.set_point_position(1, Vector2(to.x, to.z))
		return
	var p: CPUParticles2D = _nodes[kind][index]
	p.position = Vector2(at.x, at.z)
	p.restart()


func _fx_stop(kind: int, index: int) -> void:
	if _is_custom(kind):
		CombatFxCore.stop_scene(_roots[kind][index], _particles[kind][index])
	if kind == CombatFxCore.Kind.TRACER:
		(_nodes[kind][index] as Node2D).visible = false
	elif not _is_custom(kind):
		(_nodes[kind][index] as CPUParticles2D).emitting = false


func _fx_show(kind: int, index: int, shown: bool) -> void:
	(_nodes[kind][index] as Node2D).visible = shown


func _fx_move(kind: int, index: int, at: Vector3) -> void:
	(_nodes[kind][index] as Node2D).position = Vector2(at.x, at.z)


# A new instance of the custom scene of `kind`, or null for the built-in look (also when its root is not a
# Node2D, which is reported once per kind).
func _custom(kind: int) -> Node2D:
	var scene := scene_of(kind)
	if scene == null or _wrong_root.has(kind):
		return null
	var root := scene.instantiate()
	if root is Node2D:
		return root
	_wrong_root[kind] = true
	push_error("CombatFx2D: the %s scene's root must be a Node2D; using the built-in effect" %
			CombatFxCore.Kind.keys()[kind].to_lower())
	root.free()
	return null


func _is_custom(kind: int) -> bool:
	return not _roots[kind].is_empty()


# amount, lifetime, size, speed, colors, continuous (sizes and speeds in world units)
func _emitter(kind: int) -> CPUParticles2D:
	var p := CPUParticles2D.new()
	var spec: Array
	match kind:
		CombatFxCore.Kind.MUZZLE:
			spec = [4, 0.1, 0.2, 1.5, [Color(1, 1, 0.8), Color(1, 0.6, 0.2, 0)], false]
		CombatFxCore.Kind.IMPACT:
			spec = [8, 0.3, 0.1, 2.5, [Color(1, 0.95, 0.6), Color(1, 0.5, 0.1), Color(0.6, 0.2, 0.1, 0)], false]
		CombatFxCore.Kind.DESTRUCTION:
			spec = [24, 0.9, 0.3, 3.0, [Color(1, 1, 0.8), Color(1, 0.55, 0.15), Color(0.15, 0.15, 0.15, 0)], false]
		_:
			spec = [8, 1.4, 0.4, 0.5, [Color(0.4, 0.4, 0.4, 0.7), Color(0.2, 0.2, 0.2, 0)], true]
	var size: float = spec[2] * effect_scale
	p.amount = spec[0]
	p.lifetime = spec[1]
	p.local_coords = true
	p.texture = _soft_disc
	# The texture is SOFT_DISC_SIZE pixels wide; scale it to `size` local units.
	p.scale_amount_min = size * 0.6 / CombatFxCore.SOFT_DISC_SIZE
	p.scale_amount_max = size / CombatFxCore.SOFT_DISC_SIZE
	p.initial_velocity_min = spec[3] * effect_scale * 0.4
	p.initial_velocity_max = spec[3] * effect_scale
	p.gravity = Vector2(0, -0.6 * effect_scale) if spec[5] else Vector2.ZERO
	p.direction = Vector2.UP
	p.spread = 20.0 if spec[5] else 180.0
	p.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = size * 0.5
	p.one_shot = not spec[5]
	p.explosiveness = 0.0 if spec[5] else 0.9
	p.color_ramp = CombatFxCore.ramp(spec[4])
	p.emitting = false
	return p
