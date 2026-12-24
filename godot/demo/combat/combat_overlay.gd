extends Node
## Debug overlay of the combat demo (M6-08): per live unit its health, shield (#378), attack cooldown, attack range,
## stance (#339, red's units) and current target, plus the bolt cooldown on Bravo's leader. It only reads the demo's public state
## and the bridges' getters; refresh() redraws it. 2D draws on a canvas, 3D uses lines and Label3Ds.

const CombatUnit := preload("res://demo/combat/combat_unit.gd")

const RANGE_COLOR := Color(1, 1, 1, 0.25)
const TARGET_COLOR := Color(1, 0.3, 0.3, 0.8)
const SEGMENTS := 32

## The combat demo (combat_demo.gd); set before the overlay enters the tree.
var demo: Node
## EntityId -> the unit's text: health, cooldowns, target.
var texts: Dictionary = {}

var _canvas: Node2D
var _lines: MeshInstance3D
var _mesh := ImmediateMesh.new()
var _labels: Dictionary = {}


func _ready() -> void:
	if demo.dimension == 3:
		_lines = MeshInstance3D.new()
		_lines.mesh = _mesh
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.vertex_color_use_as_albedo = true
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_lines.material_override = material
		add_child(_lines)
	else:
		_canvas = Node2D.new()
		_canvas.z_index = 10
		_canvas.draw.connect(_draw_2d)
		add_child(_canvas)


## Recomputes the texts and redraws.
func refresh() -> void:
	texts.clear()
	for unit: CombatUnit in demo.units.values():
		if unit.is_alive():
			texts[unit.entity_id] = _text_of(unit)
	if demo.dimension == 3:
		_draw_3d()
	else:
		_canvas.queue_redraw()


func _text_of(unit: CombatUnit) -> String:
	var lines := PackedStringArray(["%d/%d hp" % [unit.health.current_health, unit.health.max_health]])
	if unit.shield != null:
		lines.append("%d/%d shield%s" % [unit.shield.get_current(), unit.shield.get_maximum(),
				" (down)" if unit.shield.is_broken() else ""])
	if unit.attack.get_damage() > 0:
		lines.append("atk %.1f s" % unit.attack.get_cooldown_remaining() if unit.attack.get_cooldown_remaining() > 0.0 else "atk ready")
	if unit.stance >= 0:
		lines.append(UnitStances.name_of(unit.stance))
	if unit.entity_id == demo.bravo.get_leader():
		var cd: float = demo.bolt.get_cooldown_remaining()
		lines.append("bolt %.1f s" % cd if cd > 0.0 else "bolt ready")
	var enemy: CombatUnit = demo.target_of(unit)
	if enemy != null and unit.attack.get_damage() > 0:
		lines.append("-> %s" % enemy.name)
	return "\n".join(lines)


func _screen(ground: Vector2) -> Vector2:
	return GenreDemoView.ORIGIN_2D + ground * GenreDemoView.SCALE_2D


func _draw_2d() -> void:
	var font := ThemeDB.fallback_font
	for unit: CombatUnit in demo.units.values():
		if not unit.is_alive():
			continue
		var at := _screen(unit.pos)
		if unit.attack.get_range() > 0.0:
			_canvas.draw_arc(at, unit.attack.get_range() * GenreDemoView.SCALE_2D, 0.0, TAU, SEGMENTS, RANGE_COLOR, 1.0)
		var enemy: CombatUnit = demo.target_of(unit)
		if enemy != null and unit.attack.get_damage() > 0:
			_canvas.draw_line(at, _screen(enemy.pos), TARGET_COLOR, 1.0)
		var ratio := float(unit.health.current_health) / float(maxi(unit.health.max_health, 1))
		var bar := Vector2(at.x - 14, at.y - 22)
		_canvas.draw_rect(Rect2(bar, Vector2(28, 4)), Color(0.2, 0.2, 0.2))
		_canvas.draw_rect(Rect2(bar, Vector2(28 * ratio, 4)), Color(0.3, 0.9, 0.3))
		if unit.shield != null:
			# The shield bar reads the presentation data only: the fraction.
			var shield_bar := bar - Vector2(0, 6)
			_canvas.draw_rect(Rect2(shield_bar, Vector2(28, 4)), Color(0.2, 0.2, 0.2))
			_canvas.draw_rect(Rect2(shield_bar, Vector2(28 * unit.shield.get_fraction(), 4)), Color(0.4, 0.7, 1.0))
		if texts.has(unit.entity_id):
			_canvas.draw_multiline_string(font, at + Vector2(14, -8), texts[unit.entity_id], HORIZONTAL_ALIGNMENT_LEFT, -1, 10)


func _draw_3d() -> void:
	_mesh.clear_surfaces()
	var any := false
	for unit: CombatUnit in demo.units.values():
		if unit.is_alive() and (unit.attack.get_range() > 0.0 or demo.target_of(unit) != null):
			any = true
	if any:
		_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
		for unit: CombatUnit in demo.units.values():
			if not unit.is_alive():
				continue
			var at := Vector3(unit.pos.x, 0.05, unit.pos.y)
			var reach := unit.attack.get_range()
			if reach > 0.0:
				for i in SEGMENTS:
					for k: int in [i, i + 1]:
						var a := TAU * float(k) / SEGMENTS
						_mesh.surface_set_color(RANGE_COLOR)
						_mesh.surface_add_vertex(at + Vector3(cos(a), 0.0, sin(a)) * reach)
			var enemy: CombatUnit = demo.target_of(unit)
			if enemy != null and unit.attack.get_damage() > 0:
				_mesh.surface_set_color(TARGET_COLOR)
				_mesh.surface_add_vertex(at + Vector3.UP * 0.5)
				_mesh.surface_set_color(TARGET_COLOR)
				_mesh.surface_add_vertex(Vector3(enemy.pos.x, 0.55, enemy.pos.y))
		_mesh.surface_end()
	for id: int in _labels.keys():
		if not texts.has(id):
			(_labels[id] as Label3D).queue_free()
			_labels.erase(id)
	for id: int in texts:
		if not _labels.has(id):
			var created := Label3D.new()
			created.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			created.font_size = 28
			created.pixel_size = 0.01
			created.no_depth_test = true
			add_child(created)
			_labels[id] = created
		var unit: CombatUnit = demo.units[id]
		var label: Label3D = _labels[id]
		label.text = texts[id]
		label.position = Vector3(unit.pos.x, 1.4, unit.pos.y)
