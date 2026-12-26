@tool
@icon("res://addons/cohors/icons/battlefield_marks.svg")
class_name BattlefieldMarks3D
extends Node3D
## What destroyed entities leave on a 3D battlefield: debris pieces that fly out, land on the ground and
## fade, and ground marks (scorch, crater, stain, as Decal nodes) that fade much later. Each entity's
## DebrisProfile says what it leaves; an entity without one leaves nothing. Pure presentation: no physics
## bodies, nothing that reaches navigation, vision or the simulation. Pools, events and fog live in
## BattlefieldMarksCore; this node draws.
##
## Wire it with the same `combat_channel` (E-04) as CombatFx3D. Pieces sit at the entity's global position
## (or `core.position_of`) and land on `ground_y` (or `core.ground_height`); keep this node at the origin.
## Marks are decals, so they need the Forward+ or Mobile renderer; they project onto what lies within
## `mark_depth` of the ground, limited to `mark_cull_mask`. Fading pieces shrink as they fade, so they fade
## out on the Mobile renderer too, where `GeometryInstance3D.transparency` has no effect.

## E-04 channel: ENTITY_DESTROYED leaves debris and a mark.
@export var combat_channel: EventChannel
## Optional: debris and marks at cells the local team does not see are hidden; seen marks stay while
## their cell is explored.
@export var vision: VisionManager
## Optional: resolves the EntityIds of events to entity nodes (or set `core.resolve`).
@export var registry: EntityRegistry
## Preallocated debris bursts; the oldest is reused.
@export_range(0, 512, 1) var max_debris := 24
## Preallocated pieces per burst.
@export_range(1, 64, 1) var max_pieces := 12
## Preallocated ground marks; the oldest is reused.
@export_range(0, 1024, 1) var max_marks := 64
## Ground height when `core.ground_height` is not set.
@export var ground_y := 0.0
## Height of a mark's projection box, centred on the ground.
@export_range(0.05, 10.0, 0.05, "or_greater") var mark_depth := 0.6
## Render layers the marks project onto.
@export_flags_3d_render var mark_cull_mask := 0xFFFFF

var core: BattlefieldMarksCore

# Per debris slot: its holder and its max_pieces MeshInstance3D.
var _debris: Array[Node3D] = []
var _pieces: Array[Array] = []
var _marks: Array[Decal] = []
# The color of each mark, its alpha the full opacity.
var _mark_colors := PackedColorArray()
# The last pose of each piece (burst b's pieces from b * max_pieces); a fade scales it down.
var _poses: Array[Transform3D] = []
var _box: BoxMesh
var _material: StandardMaterial3D
var _soft_disc: GradientTexture2D


func _ready() -> void:
	if NodeWarnings.idle_in_editor(self):
		return
	core = BattlefieldMarksCore.new(self)
	core.max_debris = max_debris
	core.max_pieces = max_pieces
	core.max_marks = max_marks
	core.ground_y = ground_y
	core.registry = registry
	_box = BoxMesh.new()
	_material = StandardMaterial3D.new()
	_material.albedo_color = Color(0.22, 0.2, 0.19)
	_material.roughness = 0.9
	_soft_disc = CombatFxCore.soft_disc()
	_mark_colors.resize(max_marks)
	_poses.resize(max_debris * max_pieces)
	core.make_pools()
	core.vision = vision
	if combat_channel != null:
		core.bind_channel(combat_channel)


## The scene tree warnings (#398): the combat channel this node listens on.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	NodeWarnings.add(warnings, NodeWarnings.missing_channel(combat_channel, "combat_channel", &"combat", "no scorch mark or debris appears"))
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


# --- BattlefieldMarksCore view ----------------------------------------------------------------------

func _marks_make(kind: int, index: int) -> void:
	if kind == BattlefieldMarksCore.Kind.MARK:
		var decal := Decal.new()
		decal.name = "Mark%d" % index
		decal.texture_albedo = _soft_disc
		decal.cull_mask = mark_cull_mask
		decal.visible = false
		add_child(decal)
		_marks.append(decal)
		return
	var holder := Node3D.new()
	holder.name = "Debris%d" % index
	holder.visible = false
	var pieces := []
	for p in max_pieces:
		var piece := MeshInstance3D.new()
		piece.mesh = _box
		piece.material_override = _material
		holder.add_child(piece)
		pieces.append(piece)
	add_child(holder)
	_debris.append(holder)
	_pieces.append(pieces)


func _marks_debris_start(index: int, profile: DebrisProfile, count: int) -> void:
	var pieces: Array = _pieces[index]
	var meshes := profile.meshes
	for p in pieces.size():
		var piece: MeshInstance3D = pieces[p]
		piece.visible = p < count
		if p >= count:
			continue
		var mesh: Mesh = meshes[p % meshes.size()] if not meshes.is_empty() else null
		piece.mesh = mesh if mesh != null else _box
		piece.material_override = profile.material if profile.material != null else _material
		piece.transparency = 0.0


func _marks_debris_pose(index: int, piece: int, at: Vector3, _height: float, axis: Vector3, angle: float,
		size: float) -> void:
	var pose := Transform3D(Basis(axis, angle).scaled(Vector3.ONE * size), at)
	_poses[index * max_pieces + piece] = pose
	(_pieces[index][piece] as MeshInstance3D).transform = pose


func _marks_mark_start(index: int, at: Vector3, angle: float, size: float, profile: DebrisProfile) -> void:
	var decal := _marks[index]
	decal.position = at
	decal.rotation = Vector3(0.0, angle, 0.0)
	decal.size = Vector3(size, mark_depth, size)
	decal.texture_albedo = profile.mark_texture if profile.mark_texture != null else _soft_disc
	_mark_colors[index] = profile.mark_color
	decal.modulate = profile.mark_color


func _marks_fade(kind: int, index: int, alpha: float) -> void:
	if kind == BattlefieldMarksCore.Kind.MARK:
		var color := _mark_colors[index]
		color.a *= alpha
		_marks[index].modulate = color
		return
	var pieces: Array = _pieces[index]
	var shrink := maxf(alpha, 0.01)
	for p in pieces.size():
		var piece: MeshInstance3D = pieces[p]
		if piece.visible:
			var pose := _poses[index * max_pieces + p]
			piece.transform = Transform3D(pose.basis * shrink, pose.origin)
			piece.transparency = 1.0 - alpha


func _marks_stop(kind: int, index: int) -> void:
	_node(kind, index).visible = false


func _marks_show(kind: int, index: int, shown: bool) -> void:
	_node(kind, index).visible = shown


func _node(kind: int, index: int) -> Node3D:
	return _marks[index] if kind == BattlefieldMarksCore.Kind.MARK else _debris[index]
