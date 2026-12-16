extends Node
## Crowd stress demo (M3-09): 1,000 units cross a choke point and come back, in 2D or 3D, with the
## framework's movement path (grid paths, MovementSystem, native or C# steering, a formation layout
## for every group order). The scene is a CrowdWorld plus a fixed camera and a text overlay; the 2D and
## 3D scenes differ only in `dimension`. Keys: S switches the steering backend between C# (managed) and
## C++ (native) while it runs; R restarts the route with the same seed.
##
## The measured, reproducible numbers come from the benchmark scenarios (crowd_2d, crowd_3d), not from
## this overlay; see docs/performance/crowd/README.md.

const SAMPLE_WINDOW := 120

@export_enum("2D:2", "3D:3") var dimension := 2
@export_range(1, 1024) var unit_count := 1000
@export var seed := 1
@export_enum("Auto:0", "Managed:1", "Native:2") var steering_backend := MovementProfile.STEERING_AUTO

var world: CrowdWorld
var _label: Label
var _samples := PackedFloat32Array()


func _ready() -> void:
	_label = Label.new()
	_label.position = Vector2(12, 8)
	_label.add_theme_color_override(&"font_shadow_color", Color.BLACK)
	_label.add_theme_constant_override(&"shadow_offset_x", 1)
	_label.add_theme_constant_override(&"shadow_offset_y", 1)
	var layer := CanvasLayer.new()
	layer.add_child(_label)
	add_child(layer)
	_start()


func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.keycode == KEY_S and world != null:
		var native_now := world.get_steering_implementation() == "native"
		world.set_steering_backend(MovementProfile.STEERING_MANAGED if native_now else MovementProfile.STEERING_NATIVE)
		_samples.clear()
	elif event.keycode == KEY_R:
		_start()


func _physics_process(_delta: float) -> void:
	if world == null or not world.get_error().is_empty():
		return
	var started := Time.get_ticks_usec()
	world.step()
	_samples.append((Time.get_ticks_usec() - started) / 1000.0)
	if _samples.size() > SAMPLE_WINDOW:
		_samples = _samples.slice(_samples.size() - SAMPLE_WINDOW)


func _process(_delta: float) -> void:
	if world == null:
		return
	var sorted := _samples.duplicate()
	sorted.sort()
	var p50 := sorted[sorted.size() / 2] if not sorted.is_empty() else 0.0
	var p95 := sorted[mini(sorted.size() - 1, int(sorted.size() * 0.95))] if not sorted.is_empty() else 0.0
	var lines: PackedStringArray = [
		"Crowd %dD: %d units, seed %d" % [dimension, unit_count, seed],
		"leg %d: %d/%d at the destination, %d failed, %.1f s" % [world.leg, world.finished, unit_count, world.failed, world.leg_ticks * world.tick_delta],
		"tick (last %d): p50 %.2f ms, p95 %.2f ms; FPS %d" % [sorted.size(), p50, p95, Engine.get_frames_per_second()],
		"steering %s, neighbour index %s   [S] switch  [R] restart" % [world.get_steering_implementation(), world.get_neighbor_index_implementation()],
	]
	for result in world.legs:
		lines.append("done: leg %d, %d units, %d ticks" % [result.leg, result.finished, result.ticks])
	if not world.get_error().is_empty():
		lines.append("ERROR: " + world.get_error())
	_label.text = "\n".join(lines)


func _start() -> void:
	if world != null:
		world.queue_free()
	_samples.clear()
	world = CrowdWorld.new()
	world.dimension = dimension
	world.unit_count = unit_count
	world.seed = seed
	world.steering_backend = steering_backend
	world.auto_step = false
	world.visible_units = true
	add_child(world)
	world.add_fixed_camera()
