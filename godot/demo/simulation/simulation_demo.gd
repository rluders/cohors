extends Node
## 5,000-unit simulation demo (M4-09): the SimulationWorld, the MultiMesh backend, selection by ID, and
## batched commands, in 2D or 3D (the scenes differ only in `dimension`). It is a technical scene, not a
## game: the scripted scenario (spawn, one group order through the choke point, and back) runs by
## itself under a fixed camera. Mouse: left click or drag selects units, right click sends the selection
## to the point (one batch); Shift + right click appends the point as a waypoint (OrderPolicy.APPEND) and
## the selected units' routes are drawn with numbered markers. A + right click attack-moves (#340: the
## route legs are drawn in the attack-move colour), H holds position (Shift + H holds at the end of the
## routes). The on-screen "Attack-move" button starts the CommandManager's targeting mode (#408): the next
## left click on the map attack-moves the selection there (Shift appends it), right click or Esc cancels.
## Keys: R restarts the scenario, Ctrl + A selects every unit.
##
## The overlay is a live read-out. The measured, reproducible numbers come from the benchmark scenarios
## (simulation_demo_2d, simulation_demo_3d); see docs/performance/simulation-demo/README.md.

const SAMPLE_WINDOW := 120

@export_enum("2D:2", "3D:3") var dimension := 2
@export_range(1, 60480) var unit_count := 5000
@export var seed := 1

var world: SimulationDemoWorld
var _label: Label
var _attack_move_button: Button
var _frame_ms := PackedFloat32Array()


func _ready() -> void:
	_label = Label.new()
	_label.position = Vector2(12, 8)
	_label.add_theme_color_override(&"font_shadow_color", Color.BLACK)
	_label.add_theme_constant_override(&"shadow_offset_x", 1)
	_label.add_theme_constant_override(&"shadow_offset_y", 1)
	var layer := CanvasLayer.new()
	layer.add_child(_label)
	_attack_move_button = Button.new()
	_attack_move_button.text = "Attack-move"
	_attack_move_button.focus_mode = Control.FOCUS_NONE
	_attack_move_button.anchor_top = 1.0
	_attack_move_button.anchor_bottom = 1.0
	_attack_move_button.offset_left = 12.0
	_attack_move_button.offset_top = -48.0
	_attack_move_button.offset_right = 132.0
	_attack_move_button.offset_bottom = -12.0
	_attack_move_button.pressed.connect(_on_attack_move_pressed)
	layer.add_child(_attack_move_button)
	add_child(layer)
	_start()


func _unhandled_input(event: InputEvent) -> void:
	if world == null or not world.is_built():
		return
	if event.is_action_pressed("command"):
		_order_selection(event.position if event is InputEventMouse else get_viewport().get_mouse_position())
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R:
			_start()
		elif event.keycode == KEY_A and event.ctrl_pressed:
			var all: Array[int] = []
			all.assign(world.ids)
			world.selection.select_ids(all)


func _process(delta: float) -> void:
	_frame_ms.append(delta * 1000.0)
	if _frame_ms.size() > SAMPLE_WINDOW:
		_frame_ms = _frame_ms.slice(_frame_ms.size() - SAMPLE_WINDOW)
	if world == null:
		return
	var sorted := _frame_ms.duplicate()
	sorted.sort()
	var p95 := sorted[mini(sorted.size() - 1, int(sorted.size() * 0.95))]
	var stages := PackedStringArray()
	for i in SimulationDemoWorld.STAGE_NAMES.size():
		if i < world.last_stage_usec.size():
			stages.append("%s %.2f" % [SimulationDemoWorld.STAGE_NAMES[i], world.last_stage_usec[i] / 1000.0])
	var lines: PackedStringArray = [
		"Simulation %dD: %d units, seed %d, kernels %s" % [dimension, world.sim.get_unit_count() if world.is_built() else unit_count, seed, world.get_kernel_backend() if world.is_built() else "-"],
		"leg %d: %d/%d at their slot, %.1f s; %d legs done" % [world.leg, world.arrived, unit_count, world.leg_ticks / SimulationDemoWorld.TICK_RATE, world.legs.size()],
		"tick %d: simulation %.2f ms, snapshot %.2f ms, presentation %.2f ms" % [world.total_ticks, world.last_sim_usec / 1000.0, world.last_snapshot_usec / 1000.0, world.last_present_usec / 1000.0],
		"stages (ms): " + ", ".join(stages),
		"frame p95 (last %d): %.2f ms; FPS %d; instances %d; nodes %d" % [sorted.size(), p95, Engine.get_frames_per_second(), world.backend.instance_count(), world.node_count()],
		"selected %d   [Attack-move button] then click: attack-move   [click/drag] select  [right click] move  [shift + right click] add waypoint  [A + right click] attack-move  [H] hold  [ctrl + A] all  [R] restart" % world.selection.get_selected_ids().size(),
	]
	if world.is_built() and world.commands.is_targeting():
		lines.append("targeting %s: [click] the point  [shift + click] append  [right click / Esc] cancel" % world.commands.get_targeting_type())
	if not world.get_error().is_empty():
		lines.append("ERROR: " + world.get_error())
	_label.text = "\n".join(lines)


func _start() -> void:
	if world != null:
		remove_child(world)
		world.free()
	_frame_ms.clear()
	world = SimulationDemoWorld.new()
	world.dimension = dimension
	world.unit_count = unit_count
	world.seed = seed
	world.interactive = true
	add_child(world)
	var error := world.build()
	if not error.is_empty():
		push_error("SimulationDemo: " + error)
		return
	world.add_fixed_camera()
	world.commands.targeting_cursors = {Command.ATTACK_MOVE: Input.CURSOR_CROSS}


## The command card's "Attack-move": targeting starts (nothing happens without a selection), and the next
## click on the map is the order.
func _on_attack_move_pressed() -> void:
	if world != null and world.is_built():
		world.commands.begin_targeting(Command.ATTACK_MOVE)


## One MOVE for the whole selection to the ground point under the cursor: one command, one batch. With
## the CommandManager's queue action held (Shift) it is appended to the units' routes, else it replaces them;
## with its attack-move action held (A) it is an ATTACK_MOVE.
func _order_selection(screen_position: Vector2) -> void:
	var selected := world.selection.get_selected_ids()
	if selected.is_empty():
		return
	var ground: Variant = Picking.for_viewport(get_viewport()).screen_to_world(screen_position)
	if ground == null:
		return
	var command := Command.create(world.commands.input_order_type(), world.commands.team, selected, EntityId.INVALID, ground)
	command.policy = world.commands.input_policy()
	world.commands.enqueue(command)
