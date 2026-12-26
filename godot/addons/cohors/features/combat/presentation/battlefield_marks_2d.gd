@tool
@icon("res://addons/cohors/icons/battlefield_marks.svg")
class_name BattlefieldMarks2D
extends Node2D
## The 2D counterpart of BattlefieldMarks3D: debris sprites that fly out, land and fade, and fading ground
## marks (scorch, crater, stain) drawn as sprites under them. Pools, events and fog live in
## BattlefieldMarksCore. A simulation position (x, height, z) is drawn at local (x, z), and a flying
## piece is lifted up the screen by its height above the ground, so it hops out and lands. Place this node
## under the same transform as your entities (or a scaled root that maps world units to pixels, then set
## `effect_scale` to 1), and below them in draw order: marks are ground decoration. Unless `core.position_of`
## is set, an entity's position is its global position brought into this node's space and divided by
## `effect_scale`, so effects land on the entity under any parent transform. With a VisionManager, positions
## must be in its plane: leave this node untransformed.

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
## Size of pieces and marks in local units per world unit (24 for a 24 px/unit map drawn unscaled).
@export_range(0.01, 1000.0, 0.01, "or_greater") var effect_scale := 1.0

## Side in pixels of the default piece texture.
const PIECE_TEXTURE_SIZE := 8

var core: BattlefieldMarksCore

# Per debris slot: its holder and its max_pieces Sprite2D. Marks sit under _mark_layer, drawn first.
var _mark_layer: Node2D
var _debris: Array[Node2D] = []
var _pieces: Array[Array] = []
var _marks: Array[Sprite2D] = []
var _mark_colors := PackedColorArray()
var _square: ImageTexture
var _soft_disc: GradientTexture2D


func _ready() -> void:
	if NodeWarnings.idle_in_editor(self):
		return
	core = BattlefieldMarksCore.new(self)
	core.max_debris = max_debris
	core.max_pieces = max_pieces
	core.max_marks = max_marks
	core.registry = registry
	core.position_of = _entity_position
	var image := Image.create(PIECE_TEXTURE_SIZE, PIECE_TEXTURE_SIZE, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	_square = ImageTexture.create_from_image(image)
	_soft_disc = CombatFxCore.soft_disc()
	_mark_colors.resize(max_marks)
	_mark_layer = Node2D.new()
	_mark_layer.name = "Marks"
	add_child(_mark_layer)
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


# The default `core.position_of`: the entity's global position in this node's space, in world units.
func _entity_position(entity: Node) -> Variant:
	if not (entity is Node2D) or not entity.is_inside_tree():
		return null
	var local := to_local((entity as Node2D).global_position) / effect_scale
	return Vector3(local.x, 0.0, local.y)


# --- BattlefieldMarksCore view ----------------------------------------------------------------------

func _marks_make(kind: int, index: int) -> void:
	if kind == BattlefieldMarksCore.Kind.MARK:
		var sprite := Sprite2D.new()
		sprite.name = "Mark%d" % index
		sprite.texture = _soft_disc
		sprite.visible = false
		_mark_layer.add_child(sprite)
		_marks.append(sprite)
		return
	var holder := Node2D.new()
	holder.name = "Debris%d" % index
	holder.visible = false
	var pieces := []
	for p in max_pieces:
		var piece := Sprite2D.new()
		piece.texture = _square
		holder.add_child(piece)
		pieces.append(piece)
	add_child(holder)
	_debris.append(holder)
	_pieces.append(pieces)


func _marks_debris_start(index: int, profile: DebrisProfile, count: int) -> void:
	var pieces: Array = _pieces[index]
	var textures := profile.textures
	_debris[index].modulate = Color.WHITE
	for p in pieces.size():
		var piece: Sprite2D = pieces[p]
		piece.visible = p < count
		if p >= count:
			continue
		var texture: Texture2D = textures[p % textures.size()] if not textures.is_empty() else null
		piece.texture = texture if texture != null else _square
		piece.modulate = profile.color


func _marks_debris_pose(index: int, piece: int, at: Vector3, height: float, _axis: Vector3, angle: float,
		size: float) -> void:
	var sprite: Sprite2D = _pieces[index][piece]
	sprite.position = Vector2(at.x, at.z - height) * effect_scale
	sprite.rotation = angle
	sprite.scale = Vector2.ONE * (size * effect_scale / maxf(sprite.texture.get_width(), 1.0))


func _marks_mark_start(index: int, at: Vector3, angle: float, size: float, profile: DebrisProfile) -> void:
	var sprite := _marks[index]
	sprite.texture = profile.mark_texture if profile.mark_texture != null else _soft_disc
	sprite.position = Vector2(at.x, at.z) * effect_scale
	sprite.rotation = angle
	sprite.scale = Vector2.ONE * (size * effect_scale / maxf(sprite.texture.get_width(), 1.0))
	_mark_colors[index] = profile.mark_color
	sprite.modulate = profile.mark_color


func _marks_fade(kind: int, index: int, alpha: float) -> void:
	if kind == BattlefieldMarksCore.Kind.MARK:
		var color := _mark_colors[index]
		color.a *= alpha
		_marks[index].modulate = color
	else:
		_debris[index].modulate = Color(1, 1, 1, alpha)


func _marks_stop(kind: int, index: int) -> void:
	_node(kind, index).visible = false


func _marks_show(kind: int, index: int, shown: bool) -> void:
	_node(kind, index).visible = shown


func _node(kind: int, index: int) -> Node2D:
	return _marks[index] if kind == BattlefieldMarksCore.Kind.MARK else _debris[index]
