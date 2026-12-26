extends Node
## Downed state and rescue demo (#455). Three blue soldiers stand in the open; a red turret with three shells puts
## each of them down. Every soldier has a DamageableComponent and a DownedComponent, so a shot that takes health to
## 0 puts the soldier down instead of destroying it. A medic walks to the downed soldiers one after another, in
## list order, and works on each one with `DownedComponent.begin_rescue`; a rescued soldier stands up with half its
## health and falls back. The medic is too late for the last one: its bleed-out timer runs out while the medic still
## works on the second soldier, and ENTITY_DESTROYED credits the kill to the turret that put it down. A timer stops
## while a rescuer works, so a soldier the medic reached in time is never lost.
##
## The scene plays itself; there are no controls. Positions are on the ground plane ((x, y) in 2D, (x, z) in 3D);
## the demo moves the units in straight lines and drives everything from one fixed step (`step()`), so the 2D and
## 3D scenes play the same ticks.

## Emitted once, when the last soldier was rescued or lost.
signal scenario_completed

const SOLDIER_NAMES := ["Alpha", "Bravo", "Charlie"]
const SOLDIER_POSITIONS := [Vector2(6, 4), Vector2(6, 8), Vector2(6, 12)]
const MEDIC_START := Vector2(1, 8)
const TURRET_POSITION := Vector2(16, 8)
## Ticks at which the turret fires its three shells, each at the first soldier still standing.
const SHOT_TICKS := [30, 50, 70]
const SHOT_DAMAGE := 45
const SOLDIER_HEALTH := 40
## World units per tick.
const MEDIC_SPEED := 0.15
const RETREAT_SPEED := 0.1
const RETREAT_X := 1.0
## Downed rules of every soldier: 120 ticks to bleed out, 60 ticks of rescue work, back with half its health.
const BLEED_OUT_TICKS := 120
const RESCUE_TICKS := 60
const RESCUE_SHARE := 0.5
const RESCUE_RANGE := 1.2
const WORLD := Vector2(18, 16)

@export_enum("2D:2", "3D:3") var dimension := 2
## Step in _physics_process. Turn it off to call step() yourself (the smoke test does).
@export var auto_step := true

## The combat channel every DamageableComponent publishes on.
var channel := EventChannel.new()
var soldiers: Array[Node] = []
var medic: Node
var turret: Node
var tick := 0
var completed := false
## One line per rescue and loss, in order, for the overlay and the smoke test.
var outcomes: Array[String] = []

var _registry := EntityRegistry.new()
var _shells_fired := 0
var _patient: Node
var _retreating: Dictionary = {}
var _label := Label.new()


func _ready() -> void:
	channel.domain = &"combat"
	channel.warn_without_listeners = false
	add_child(_registry)
	_build_view()
	turret = _entity("Turret", 1, TURRET_POSITION, Color(0.9, 0.3, 0.25), false)
	medic = _entity("Medic", 0, MEDIC_START, Color(0.95, 0.95, 0.95), false)
	for i in SOLDIER_NAMES.size():
		var soldier := _entity(SOLDIER_NAMES[i], 0, SOLDIER_POSITIONS[i], Color(0.3, 0.55, 1.0), true)
		soldiers.append(soldier)
		var downed := _downed(soldier)
		downed.rescued.connect(_on_rescued.bind(soldier))
		downed.lost.connect(_on_lost.bind(soldier))
	var layer := CanvasLayer.new()
	layer.add_child(_label)
	_label.position = Vector2(12, 12)
	add_child(layer)
	_refresh()


func _physics_process(_delta: float) -> void:
	if auto_step and not completed:
		step()


## One fixed step of the scenario: the turret, the medic, every downed soldier, the retreats, then the overlay.
func step() -> void:
	if completed:
		return
	tick += 1
	_turret_step()
	_medic_step()
	for soldier in soldiers:
		_downed(soldier).tick()
	var retreated := true
	for soldier: Node in _retreating:
		var goal := Vector2(RETREAT_X, SOLDIER_POSITIONS[soldiers.find(soldier)].y)
		_move_towards(soldier, goal, RETREAT_SPEED)
		retreated = retreated and _plane(soldier).is_equal_approx(goal)
	_refresh()
	# Done once every soldier is rescued or lost and every rescued one has fallen back.
	if outcomes.size() == soldiers.size() and retreated:
		completed = true
		scenario_completed.emit()


## The DownedComponent of `soldier`.
func _downed(soldier: Node) -> DownedComponent:
	return BaseComponent.find_on(soldier, DownedComponent) as DownedComponent


func _health(entity: Node) -> DamageableComponent:
	return BaseComponent.find_on(entity, DamageableComponent) as DamageableComponent


func _turret_step() -> void:
	if _shells_fired >= SHOT_TICKS.size() or tick != SHOT_TICKS[_shells_fired]:
		return
	_shells_fired += 1
	for soldier in soldiers:
		# A downed soldier is not a target by default (DownedComponent.targetable_while_downed).
		if _health(soldier).is_alive() and DownedComponent.is_targetable(soldier):
			_health(soldier).apply_damage(SHOT_DAMAGE, turret.entity_id, &"", DamageableComponent.DamageSource.PROJECTILE)
			return


# The medic works on the first downed soldier in list order: it walks there, then rescues it in range.
func _medic_step() -> void:
	if _patient == null or not _downed(_patient).is_downed():
		_patient = null
		for soldier in soldiers:
			if _downed(soldier).is_downed():
				_patient = soldier
				break
	if _patient == null:
		return
	var downed := _downed(_patient)
	if downed.get_rescuers().has(medic.entity_id):
		return
	if downed.check_rescue(medic) == "out_of_range":
		_move_towards(medic, _plane(_patient), MEDIC_SPEED)
	if downed.check_rescue(medic).is_empty():
		downed.begin_rescue(medic)


func _on_rescued(rescuer: int, soldier: Node) -> void:
	outcomes.append("%s rescued by %s at tick %d" % [soldier.name, _name_of(rescuer), tick])
	_retreating[soldier] = true


func _on_lost(killer: int, cause: StringName, soldier: Node) -> void:
	outcomes.append("%s lost (%s) at tick %d, kill: %s" % [soldier.name, cause, tick, _name_of(killer)])
	soldier.visible = false


func _name_of(id: int) -> String:
	var node := _registry.resolve(id) as Node
	return String(node.name) if node != null else "-"


func _refresh() -> void:
	var lines: Array[String] = ["Downed state and rescue (#455)  tick %d  shells left %d" % [
		tick, SHOT_TICKS.size() - _shells_fired]]
	for soldier in soldiers:
		var downed := _downed(soldier)
		var health := _health(soldier)
		var state := "%d hp" % health.current_health
		if downed.is_downed():
			state = "DOWN, bleeds out in %d ticks" % downed.get_ticks_left()
			if EntityId.is_valid(downed.get_rescuer()):
				state += ", rescue %d%%" % roundi(downed.get_rescue_progress() * 100.0)
		elif not health.is_alive():
			state = "lost"
		lines.append("%s: %s" % [soldier.name, state])
		_pose(soldier, downed.is_downed())
	lines.append_array(outcomes)
	_label.text = "\n".join(lines)


func _build_view() -> void:
	if dimension == 2:
		var camera := Camera2D.new()
		camera.position = WORLD * 0.5
		camera.zoom = Vector2(36, 36)
		add_child(camera)
	else:
		var camera := Camera3D.new()
		add_child(camera)
		camera.look_at_from_position(Vector3(WORLD.x * 0.5, 16, WORLD.y + 6), Vector3(WORLD.x * 0.5, 0, WORLD.y * 0.5))
		var light := DirectionalLight3D.new()
		add_child(light)
		light.rotation_degrees = Vector3(-60, 30, 0)
		var ground := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = WORLD
		ground.mesh = plane
		ground.position = Vector3(WORLD.x * 0.5, 0, WORLD.y * 0.5)
		add_child(ground)


# An entity node (UnitEntity2D or UnitEntity) with a DamageableComponent, a DownedComponent when `downable`, and
# a plain visual. The demo steps every DownedComponent itself (auto_step off).
func _entity(entity_name: String, team: int, at: Vector2, color: Color, downable: bool) -> Node:
	var entity: Node
	if dimension == 2:
		entity = UnitEntity2D.new()
	else:
		entity = UnitEntity.new()
	entity.name = entity_name
	entity.team = team
	var components := Node.new()
	components.name = "Components"
	entity.add_child(components)
	var health := DamageableComponent.new()
	health.max_health = SOLDIER_HEALTH
	health.is_repairable = false
	health.event_channel = channel
	components.add_child(health)
	health.owner = entity
	if downable:
		var downed := DownedComponent.new()
		downed.bleed_out_ticks = BLEED_OUT_TICKS
		downed.rescue_ticks = RESCUE_TICKS
		downed.rescue_health_share = RESCUE_SHARE
		downed.rescue_range = RESCUE_RANGE
		downed.auto_step = false
		components.add_child(downed)
		downed.owner = entity
	entity.add_child(_visual(entity_name, color))
	add_child(entity)
	_place(entity, at)
	return entity


func _visual(text: String, color: Color) -> Node:
	if dimension == 2:
		var body := Polygon2D.new()
		body.name = "Visual"
		body.polygon = PackedVector2Array([Vector2(-0.3, -0.5), Vector2(0.3, -0.5), Vector2(0.3, 0.5), Vector2(-0.3, 0.5)])
		body.color = color
		var tag := Label.new()
		tag.text = text
		tag.scale = Vector2.ONE / 36.0
		tag.position = Vector2(-0.6, -1.2)
		body.add_child(tag)
		return body
	var mesh := MeshInstance3D.new()
	mesh.name = "Visual"
	var box := BoxMesh.new()
	box.size = Vector3(0.6, 1.6, 0.6)
	mesh.mesh = box
	mesh.position = Vector3(0, 0.8, 0)
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	mesh.material_override = material
	var label := Label3D.new()
	label.text = text
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = Vector3(0, 1.4, 0)
	mesh.add_child(label)
	return mesh


# A downed soldier lies down: rotated a quarter turn (in 3D on its side, near the ground) and greyed out.
func _pose(soldier: Node, is_down: bool) -> void:
	var visual := soldier.get_node(^"Visual")
	if dimension == 2:
		visual.rotation = PI * 0.5 if is_down else 0.0
		visual.position = Vector2.ZERO
		visual.modulate = Color(0.6, 0.6, 0.6) if is_down else Color.WHITE
	else:
		visual.rotation = Vector3(0, 0, PI * 0.5) if is_down else Vector3.ZERO
		visual.position = Vector3(0, 0.3 if is_down else 0.8, 0)


func _plane(entity: Node) -> Vector2:
	if entity is Node3D:
		return Vector2(entity.position.x, entity.position.z)
	return entity.position


func _place(entity: Node, at: Vector2) -> void:
	if entity is Node3D:
		entity.position = Vector3(at.x, 0, at.y)
	else:
		entity.position = at


func _move_towards(entity: Node, goal: Vector2, speed: float) -> void:
	_place(entity, _plane(entity).move_toward(goal, speed))
