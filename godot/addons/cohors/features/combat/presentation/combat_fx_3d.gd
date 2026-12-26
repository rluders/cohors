@tool
@icon("res://addons/cohors/icons/combat_fx.svg")
class_name CombatFx3D
extends Node3D
## Pooled, fog-aware combat effects in 3D: a muzzle flash at the attacker, a tracer for hitscan attacks,
## impact sparks, a destruction burst with one short light flash, and looping smoke on entities below
## `smoke_threshold` health. Pure presentation: driven by combat events, never touching health, damage
## or the simulation. Pools, events and fog live in CombatFxCore; this node draws.
##
## Wire it with `combat_channel` (E-04), `watch(attack_component)` for attack signals,
## `bind_projectiles(presenter)` for projectile misses, or call `on_attack` from your own attack code.
## Effects sit at the entity's global position (or `core.position_of`); keep this node at the origin.
##
## Custom scenes (#376): set a kind's scene (`muzzle_scene` ... `smoke_scene`) to use a game's own effect
## for it; empty keeps the built-in look. The root must be a Node3D; another root is reported once and the
## kind keeps its built-in look. Each slot instantiates the scene once, when the pools are built (never
## during play), under a holder placed at the effect and scaled by `effect_scale`. A new slot is idle: its
## particle nodes are stopped before it enters the tree, and it stays hidden until it is first played.
## Playing calls the root's `play()` when it has one, otherwise restarts every particle node (CPU or GPU) in
## the scene; stopping calls `stop()`, otherwise ends their emission. A tracer scene is modelled one unit
## long along Z and centred on the origin: it is placed between the two ends, faces the target and is
## stretched to the distance. A custom destruction scene gets no built-in light flash. Set `durations` when
## a scene runs longer than the built-in effect.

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
## Peak energy of the destruction light; it fades out in FLASH_SECONDS.
@export_range(0.0, 16.0, 0.1) var flash_energy := 4.0
## Size of every effect, built-in or custom, relative to its authored size (1 = as built).
@export_range(0.01, 100.0, 0.01, "or_greater") var effect_scale := 1.0

@export_group("Custom scenes")
## Replaces the muzzle flash; empty keeps the built-in one. Root: Node3D (see the class description).
@export var muzzle_scene: PackedScene
## Replaces the hitscan tracer: one unit long along Z, centred on the origin, stretched to the distance.
@export var tracer_scene: PackedScene
## Replaces the impact sparks.
@export var impact_scene: PackedScene
## Replaces the destruction burst and its light flash.
@export var destruction_scene: PackedScene
## Replaces the looping damage smoke; it should emit until stopped.
@export var smoke_scene: PackedScene
## Seconds a slot of each burst kind (muzzle, tracer, impact, destruction) stays busy: raise one when a
## custom scene runs longer than the built-in effect.
@export var durations: Array[float] = CombatFxCore.DURATIONS.duplicate()
@export_group("")

const FLASH_SECONDS := 0.2

var core: CombatFxCore

# kind -> Array of the node placed per slot (holder), and of its emitter (CPUParticles3D, the tracer mesh, or
# the root of a custom scene).
var _holders: Array[Array] = []
var _emitters: Array[Array] = []
# kind -> Array[Node] of the particle nodes of each slot's custom scene; empty for built-in kinds.
var _particles: Array[Array] = []
var _lights: Array[OmniLight3D] = []
var _flash_left := PackedFloat32Array()
# Kinds whose scene had a wrong root: reported once, then built in.
var _wrong_root := {}
var _material: StandardMaterial3D
var _soft_disc: GradientTexture2D
var _quad: QuadMesh
var _tracer_mesh: BoxMesh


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
	_make_resources()
	for kind in CombatFxCore.Kind.size():
		_holders.append([])
		_emitters.append([])
		_particles.append([])
	core.make_pools()
	# One flash per built-in destruction slot: none when the kind is really custom.
	_flash_left.resize(_lights.size())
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
	for i in _flash_left.size():
		if _flash_left[i] > 0.0:
			_flash_left[i] = maxf(_flash_left[i] - delta, 0.0)
			_lights[i].light_energy = flash_energy * _flash_left[i] / FLASH_SECONDS
			_lights[i].visible = _flash_left[i] > 0.0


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
	var holder := Node3D.new()
	holder.name = "%s%d" % [CombatFxCore.Kind.keys()[kind].capitalize(), index]
	var emitter: Node3D = _custom(kind)
	var custom := emitter != null
	if custom:
		# A tracer's holder gets its width and length in _fx_play.
		holder.scale = Vector3.ONE * effect_scale
		var particles := CombatFxCore.particles_in(emitter)
		CombatFxCore.stop_particles(particles)
		_particles[kind].append(particles)
		holder.visible = false
	elif kind == CombatFxCore.Kind.TRACER:
		var mesh := MeshInstance3D.new()
		mesh.mesh = _tracer_mesh
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		emitter = mesh
		holder.visible = false
	else:
		emitter = _emitter(kind)
	holder.add_child(emitter)
	if kind == CombatFxCore.Kind.DESTRUCTION and not custom:
		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.65, 0.3)
		light.omni_range = 6.0 * effect_scale
		light.position = Vector3(0, effect_scale, 0)
		light.visible = false
		holder.add_child(light)
		_lights.append(light)
	add_child(holder)
	_holders[kind].append(holder)
	_emitters[kind].append(emitter)


func _fx_play(kind: int, index: int, at: Vector3, to: Vector3) -> void:
	var holder: Node3D = _holders[kind][index]
	if kind == CombatFxCore.Kind.TRACER:
		var span := to - at
		var length := maxf(span.length(), 0.001)
		var direction := span / length if span.length() > 0.001 else Vector3.FORWARD
		var up := Vector3.UP if absf(direction.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
		var width := effect_scale if _is_custom(kind) else 0.05 * effect_scale
		var basis := Basis.looking_at(direction, up) * Basis.from_scale(Vector3(width, width, length))
		holder.transform = Transform3D(basis, at + span * 0.5)
		if _is_custom(kind):
			CombatFxCore.play_scene(_emitters[kind][index], _particles[kind][index])
		return
	holder.position = at
	if _is_custom(kind):
		CombatFxCore.play_scene(_emitters[kind][index], _particles[kind][index])
		return
	(_emitters[kind][index] as CPUParticles3D).restart()
	if kind == CombatFxCore.Kind.DESTRUCTION:
		_flash_left[index] = FLASH_SECONDS
		_lights[index].light_energy = flash_energy
		_lights[index].visible = true


func _fx_stop(kind: int, index: int) -> void:
	if _is_custom(kind):
		CombatFxCore.stop_scene(_emitters[kind][index], _particles[kind][index])
	if kind == CombatFxCore.Kind.TRACER:
		(_holders[kind][index] as Node3D).visible = false
	elif not _is_custom(kind):
		(_emitters[kind][index] as CPUParticles3D).emitting = false


func _fx_show(kind: int, index: int, shown: bool) -> void:
	(_holders[kind][index] as Node3D).visible = shown


func _fx_move(kind: int, index: int, at: Vector3) -> void:
	(_holders[kind][index] as Node3D).position = at


# A new instance of the custom scene of `kind`, or null for the built-in look (also when its root is not a
# Node3D, which is reported once per kind).
func _custom(kind: int) -> Node3D:
	var scene := scene_of(kind)
	if scene == null or _wrong_root.has(kind):
		return null
	var root := scene.instantiate()
	if root is Node3D:
		return root
	_wrong_root[kind] = true
	push_error("CombatFx3D: the %s scene's root must be a Node3D; using the built-in effect" %
			CombatFxCore.Kind.keys()[kind].to_lower())
	root.free()
	return null


func _is_custom(kind: int) -> bool:
	return not _particles[kind].is_empty()


func _make_resources() -> void:
	# One soft round texture, alpha-blended and tinted by each emitter's colour ramp, for every particle.
	_soft_disc = CombatFxCore.soft_disc()
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.albedo_texture = _soft_disc
	_material.vertex_color_use_as_albedo = true
	_material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	# Without this the billboard drops the particle's scale, and every particle is drawn one metre wide.
	_material.billboard_keep_scale = true
	_quad = QuadMesh.new()
	_quad.material = _material
	_tracer_mesh = BoxMesh.new()
	_tracer_mesh.size = Vector3.ONE
	var tracer_material := StandardMaterial3D.new()
	tracer_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tracer_material.albedo_color = Color(1.0, 0.9, 0.5)
	_tracer_mesh.material = tracer_material


# amount, lifetime, size, speed, gravity, colors, continuous (sizes, speeds and gravity scale with effect_scale)
func _emitter(kind: int) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	var spec: Array
	match kind:
		CombatFxCore.Kind.MUZZLE:
			spec = [6, 0.1, 0.25, 2.0, Vector3.ZERO, [Color(1, 1, 0.8), Color(1, 0.6, 0.2, 0)], false]
		CombatFxCore.Kind.IMPACT:
			spec = [10, 0.35, 0.1, 3.0, Vector3(0, -6, 0), [Color(1, 0.95, 0.6), Color(1, 0.5, 0.1), Color(0.6, 0.2, 0.1, 0)], false]
		CombatFxCore.Kind.DESTRUCTION:
			spec = [32, 1.0, 0.4, 4.0, Vector3(0, -3, 0),
				[Color(1, 1, 0.8), Color(1, 0.55, 0.15), Color(0.5, 0.15, 0.05), Color(0.15, 0.15, 0.15, 0)], false]
		_:
			spec = [12, 1.6, 0.6, 0.6, Vector3(0, 0.8, 0), [Color(0.4, 0.4, 0.4, 0.7), Color(0.2, 0.2, 0.2, 0)], true]
	var size: float = spec[2] * effect_scale
	p.amount = spec[0]
	p.lifetime = spec[1]
	p.mesh = _quad
	p.scale_amount_min = size * 0.6
	p.scale_amount_max = size
	p.initial_velocity_min = spec[3] * effect_scale * 0.4
	p.initial_velocity_max = spec[3] * effect_scale
	p.gravity = spec[4] * effect_scale
	p.direction = Vector3.UP
	p.spread = 180.0 if not spec[6] else 15.0
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = size * 0.5
	p.one_shot = not spec[6]
	p.explosiveness = 0.0 if spec[6] else 0.9
	p.draw_order = CPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	p.color_ramp = CombatFxCore.ramp(spec[5])
	p.emitting = false
	return p

