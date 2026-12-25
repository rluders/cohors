extends Node
## Team modifiers demo (M10-04): two teams, each granted a doctrine as data on its TeamId through
## TeamContextBridge, with no commander entity. A doctrine is one passive modifier (build speed) plus one
## strategic capability, activated through the M10-02 AbilityRuntimeBridge. Blue's recon also gives every
## blue unit a timed buff, the "recon rush" status effect (#389): StatusEffectBridge times it and puts its
## modifier into the same AttributeBridge. The doctrine names, values and effects below are this demo's own,
## not framework content. Same script for 2D (x,y) and 3D (x,z).
##
## Left click: red barrage at the point. Right click: blue recon. R: revoke/re-grant the red doctrine.
## E: eliminate blue. Changes are staged and applied at the next tick (30 Hz).

const TICK := 1.0 / 30.0
const WIDTH := 20
const HEIGHT := 12
const RED := 1
const BLUE := 2
const DOCTRINE := 1
const BUILD_SPEED := 0
const BARRAGE := "strategic.barrage"
const RECON := "strategic.recon"
## Build speed +0.5 on each blue unit for RUSH_TICKS ticks; a second recon restarts the time.
const RUSH := "recon.rush"
const RUSH_TICKS := 90
const UNITS := {
	RED: [Vector2(4.5, 3.5), Vector2(6.5, 3.5), Vector2(8.5, 3.5)],
	BLUE: [Vector2(4.5, 8.5), Vector2(6.5, 8.5), Vector2(8.5, 8.5)],
}
const COLORS := {RED: Color(0.9, 0.3, 0.3), BLUE: Color(0.3, 0.5, 0.95)}

@export_enum("2D:2", "3D:3") var dimension := 2

var attributes := AttributeBridge.new()
var abilities := AbilityRuntimeBridge.new()
var teams := TeamContextBridge.new()
var effects := StatusEffectBridge.new()
var _tick := 0
var _acc := 0.0
var _entities := PackedInt64Array()
var _entity_teams := PackedInt32Array()
var _unit_nodes: Array[Node] = []
var _strike_node: Node
var _red_granted := true
var _rush_noted_tick := -1
## The last lines of the activation and refusal log, newest last.
var events: Array[String] = []
var _label := Label.new()


func _ready() -> void:
	attributes.configure([
		{"id": BUILD_SPEED, "key": "build_speed", "unit": "x", "default": 1.0, "min": 0.0, "max": 5.0},
	])
	abilities.register_ability(
		{"id": BARRAGE, "target_kind": 3, "target_rule": 2, "range": 0.0, "cooldown_ticks": 90}, _on_barrage)
	abilities.register_ability({"id": RECON, "target_kind": 0, "cooldown_ticks": 60}, _on_recon)
	teams.configure(attributes, abilities)
	var index := 1
	for team: int in UNITS:
		for position: Vector2 in UNITS[team]:
			_entities.append(index | (1 << 32))
			_entity_teams.append(team)
			index += 1
	var bases := PackedFloat32Array()
	bases.resize(_entities.size())
	bases.fill(1.0)
	attributes.set_base_batch(_entities, BUILD_SPEED, bases)
	effects.configure(attributes)
	var rush := StatusEffectData.new()
	rush.Id = RUSH
	rush.DurationTicks = RUSH_TICKS
	rush.Stacking = "refresh_duration"
	rush.Modifiers = [{"attribute": "build_speed", "op": 0, "value": 0.5}] as Array[Dictionary]
	var error := effects.register_effect(rush)
	assert(error.is_empty(), error)
	effects.effect_ended.connect(_on_effect_ended)
	_grant_red()
	teams.stage_grant(BLUE, DOCTRINE, [{"attribute": BUILD_SPEED, "op": 0, "value": 0.25}] as Array[Dictionary], PackedStringArray([RECON]))
	_build_view()
	var layer := CanvasLayer.new()
	layer.add_child(_label)
	add_child(layer)
	step()


func _grant_red() -> void:
	teams.stage_grant(RED, DOCTRINE, [{"attribute": BUILD_SPEED, "op": 1, "value": 1.5}] as Array[Dictionary], PackedStringArray([BARRAGE]))


func _physics_process(delta: float) -> void:
	_acc += delta
	while _acc >= TICK:
		_acc -= TICK
		step()


## One simulation tick: the team boundary first, then the status effects (a rush ends on its tick), then the
## ability runtime resolves the staged activations.
func step() -> void:
	_tick += 1
	for r: Dictionary in teams.commit(_tick):
		if r["error"] != "":
			_note("team %d %s refused: %s %s" % [r["team"], r["kind"], r["error"], r["detail"]])
	effects.tick(_tick)
	abilities.tick(_tick)
	for r: Dictionary in abilities.drain_results():
		if r["outcome"] != "Succeeded":
			_note("%s: %s" % [r["ability"], r["outcome"]])
	_refresh()


func _on_barrage(caster: int, _kind: int, _target: int, x: float, y: float, tick: int, _payload) -> Dictionary:
	_place(_strike_node, Vector2(x, y))
	_note("tick %d: team %d barrage at (%.1f, %.1f)" % [tick, _team_of(caster), x, y])
	return {"ok": true, "reason": "", "payload": null}


func _on_recon(caster: int, _kind: int, _target: int, _x: float, _y: float, tick: int, _payload) -> Dictionary:
	var team := _team_of(caster)
	for i in _entities.size():
		if _entity_teams[i] == team:
			effects.apply(RUSH, _entities[i], caster)
	_note("tick %d: team %d recon sweep" % [tick, team])
	return {"ok": true, "reason": "", "payload": null}


## The rush ends on every blue unit on the same tick: one line for all of them.
func _on_effect_ended(effect: Dictionary, reason: String) -> void:
	if effect["effect"] == RUSH and _rush_noted_tick != _tick:
		_rush_noted_tick = _tick
		_note("tick %d: recon rush ended (%s)" % [_tick, reason])


func _team_of(caster: int) -> int:
	return RED if caster == teams.get_team_owner(RED) else BLUE


func _note(line: String) -> void:
	events.append(line)
	if events.size() > 5:
		events.pop_front()


func _refresh() -> void:
	var values := unit_build_speeds()
	for i in _unit_nodes.size():
		var value: float = values[i] if not is_nan(values[i]) else 1.0
		if dimension == 2:
			(_unit_nodes[i] as Control).scale = Vector2.ONE * value
		else:
			(_unit_nodes[i] as Node3D).scale = Vector3(1.0, value, 1.0)
	var lines: Array[String] = [
		"Left click: red barrage. Right click: blue recon. R: revoke/re-grant red doctrine. E: eliminate blue.",
		"tick %d  revision %d  live team modifiers %d" % [_tick, teams.get_revision(), teams.get_modifier_count()],
		"recon rush (status effect): %s" % _rush_text(),
	]
	for team: int in [RED, BLUE]:
		var team_name := "red" if team == RED else "blue"
		var capability := BARRAGE if team == RED else RECON
		var unit_value: float = values[0 if team == RED else UNITS[RED].size()]
		lines.append("%s: team build speed %.2f, unit %.2f, capabilities %s, cooldown %d%s" % [
			team_name, teams.evaluate_teams(PackedInt32Array([team]), BUILD_SPEED)[0], unit_value,
			Array(teams.get_capabilities(team)), maxi(teams.get_cooldown_remaining(team, capability), 0),
			" (eliminated)" if teams.is_eliminated(team) else ""])
	lines.append_array(events)
	_label.text = "\n".join(lines)


func _rush_text() -> String:
	for entity in _entities:
		for effect: Dictionary in effects.get_effects(entity):
			if effect["effect"] == RUSH:
				return "+0.5 on blue units, %d ticks left" % effect["remaining_ticks"]
	return "inactive"


func _build_view() -> void:
	if dimension == 2:
		var camera := Camera2D.new()
		camera.position = Vector2(WIDTH, HEIGHT) * 0.5
		camera.zoom = Vector2(40, 40)
		add_child(camera)
	else:
		var camera := Camera3D.new()
		add_child(camera)
		camera.look_at_from_position(Vector3(WIDTH * 0.5, 16, HEIGHT * 0.5 + 10), Vector3(WIDTH * 0.5, 0, HEIGHT * 0.5))
		var light := DirectionalLight3D.new()
		add_child(light)
		light.rotation_degrees = Vector3(-60, 20, 0)
	for i in _entities.size():
		var team := _entity_teams[i]
		_unit_nodes.append(_marker(UNITS[team][i % UNITS[team].size()], COLORS[team]))
	_strike_node = _marker(Vector2(-10, -10), Color(1.0, 0.8, 0.2))


func _marker(plane: Vector2, color: Color) -> Node:
	var node: Node
	if dimension == 2:
		var rect := ColorRect.new()
		rect.color = color
		rect.size = Vector2.ONE * 0.8
		rect.pivot_offset = rect.size * 0.5
		# Clicks go through to _unhandled_input (barrage and recon), also over a marker.
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		node = rect
	else:
		var mesh := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.8, 0.8, 0.8)
		mesh.mesh = box
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		mesh.material_override = material
		node = mesh
	add_child(node)
	_place(node, plane)
	return node


func _place(node: Node, plane: Vector2) -> void:
	if dimension == 2:
		(node as Control).position = plane - (node as Control).size * 0.5
	else:
		(node as Node3D).position = Vector3(plane.x, 0.4, plane.y)


## Stages a red barrage at a ground point; it resolves at the next tick.
func barrage(point: Vector2) -> void:
	teams.stage_activate(RED, BARRAGE, 3, 0, point.x, point.y)


func recon() -> void:
	teams.stage_activate(BLUE, RECON, 0, 0, 0.0, 0.0)


## Stages the loss (or the return) of the red doctrine: its modifier and capability go (or come back) together.
func toggle_red_doctrine() -> void:
	if _red_granted:
		teams.stage_revoke(RED, DOCTRINE)
	else:
		_grant_red()
	_red_granted = not _red_granted


func eliminate_blue() -> void:
	teams.stage_eliminate(BLUE)


## Each unit's build speed through the team adapter, red units first.
func unit_build_speeds() -> PackedFloat32Array:
	return teams.evaluate_entities(_entities, _entity_teams, BUILD_SPEED)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R:
			toggle_red_doctrine()
		elif event.keycode == KEY_E:
			eliminate_blue()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			recon()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			var world: Variant = Picking.for_viewport(get_viewport()).screen_to_world(event.position)
			if world == null:
				return
			barrage(Vector2(world.x, world.z) if world is Vector3 else world)
