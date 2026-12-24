extends GdUnitTestSuite
## #383: clicks on the interface do not change the selection or issue commands. Real mouse events go
## through `Input.parse_input_event` into the root window and reach the world through a
## SubViewportContainer, so the Input singleton, the GUI and the unhandled-input pass all see them, as in
## a game. A Button covers the right part of the view.

const SANDBOX_2D := "res://demo/sandbox/sandbox_2d.tscn"
const VIEW_SIZE := Vector2i(800, 600)
## The HUD button: the right quarter of the view.
const BUTTON_RECT := Rect2(600, 0, 200, 600)

var container: SubViewportContainer
var viewport: SubViewport
var button: Button
## Mouse-button presses the button received: proof that the interface took the click.
var pressed_count := 0


func before_test() -> void:
	pressed_count = 0
	container = SubViewportContainer.new()
	container.size = Vector2(VIEW_SIZE)
	add_child(container)
	viewport = SubViewport.new()
	viewport.size = VIEW_SIZE
	viewport.own_world_3d = true
	container.add_child(viewport)


func after_test() -> void:
	# Leave no button held in the Input singleton for the next suite.
	_release(MOUSE_BUTTON_LEFT, Vector2(10, 10))
	_release(MOUSE_BUTTON_RIGHT, Vector2(10, 10))
	await _settle()
	remove_child(container)
	container.free()


## Adds the HUD button last, on its own CanvasLayer, so it is above the world.
func _add_button() -> void:
	var hud := CanvasLayer.new()
	viewport.add_child(hud)
	button = Button.new()
	button.position = BUTTON_RECT.position
	button.size = BUTTON_RECT.size
	button.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed:
			pressed_count += 1)
	hud.add_child(button)


# --- 2D: the sandbox scene ---------------------------------------------------------------------------

func _sandbox_2d() -> Node2D:
	var sandbox: Node2D = (load(SANDBOX_2D) as PackedScene).instantiate()
	viewport.add_child(sandbox)
	(sandbox.get_node("Camera") as CameraController2D).set_process(false)
	_add_button()
	await get_tree().physics_frame
	await get_tree().physics_frame
	return sandbox


func _unit_2d(sandbox: Node2D) -> Vector2:
	return Picking.for_viewport(viewport).world_to_screen((sandbox.get_node("Unit") as Node2D).global_position)


func test_2d_click_on_a_button_keeps_the_selection() -> void:
	var sandbox := await _sandbox_2d()
	var selection: SelectionManager = sandbox.get_node("SelectionManager")
	var unit_id: int = sandbox.get_node("Unit").entity_id
	await _click(_unit_2d(sandbox))
	assert_array(selection.get_selected_ids()).contains_exactly([unit_id])
	await _click(BUTTON_RECT.get_center())
	assert_int(pressed_count).is_equal(1)
	assert_array(selection.get_selected_ids()).contains_exactly([unit_id])


func test_2d_drag_from_the_world_ending_over_a_control_selects() -> void:
	var sandbox := await _sandbox_2d()
	var selection: SelectionManager = sandbox.get_node("SelectionManager")
	var box: ColorRect = selection.selection_box
	var unit := _unit_2d(sandbox)
	var start := Vector2(unit.x - 40.0, unit.y - 40.0)
	var end := Vector2(BUTTON_RECT.position.x + 20.0, unit.y + 40.0)
	await _press(MOUSE_BUTTON_LEFT, start)
	await _move(end, MOUSE_BUTTON_MASK_LEFT)
	assert_bool(selection.is_dragging).is_true()
	assert_bool(box.visible).is_true()
	assert_vector(box.position).is_equal(start)
	assert_vector(box.size).is_equal(end - start)
	await _release_and_settle(MOUSE_BUTTON_LEFT, end)
	assert_bool(selection.is_dragging).is_false()
	assert_bool(box.visible).is_false()
	assert_int(pressed_count).is_equal(0)
	assert_array(selection.get_selected_ids()).contains_exactly([sandbox.get_node("Unit").entity_id])


func test_2d_drag_from_a_control_does_nothing() -> void:
	var sandbox := await _sandbox_2d()
	var selection: SelectionManager = sandbox.get_node("SelectionManager")
	var unit_id: int = sandbox.get_node("Unit").entity_id
	await _click(_unit_2d(sandbox))
	await _press(MOUSE_BUTTON_LEFT, BUTTON_RECT.get_center())
	await _move(Vector2(10, 10), MOUSE_BUTTON_MASK_LEFT)
	assert_bool(selection.is_dragging).is_false()
	await _release_and_settle(MOUSE_BUTTON_LEFT, Vector2(10, 10))
	assert_bool(selection.is_dragging).is_false()
	assert_array(selection.get_selected_ids()).contains_exactly([unit_id])


# --- 3D: pickable bodies under a fixed camera -------------------------------------------------------

func _world_3d() -> Dictionary:
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.look_at_from_position(Vector3(0.0, 20.0, 20.0), Vector3.ZERO)
	var registry := EntityRegistry.new()
	viewport.add_child(registry)
	var selection := SelectionManager.new()
	var box := ColorRect.new()
	box.visible = false
	selection.selection_box = box
	viewport.add_child(selection)
	var hud := CanvasLayer.new()
	viewport.add_child(hud)
	hud.add_child(box)
	var soldier := _soldier(Vector3(-4, 0, 0))
	_add_button()
	await get_tree().physics_frame
	await get_tree().physics_frame
	return {"camera": camera, "selection": selection, "soldier": soldier}


func _soldier(position: Vector3) -> BaseEntity:
	var body := StaticBody3D.new()
	body.set_script(BaseEntity)
	var entity := body as Node as BaseEntity
	body.position = position
	body.collision_layer = 2
	var shape := CollisionShape3D.new()
	shape.shape = CapsuleShape3D.new()
	shape.position = Vector3(0, 1, 0)
	body.add_child(shape)
	var components := Node.new()
	components.name = "Components"
	body.add_child(components)
	var selectable := SelectableComponent.new()
	selectable.root_entity = entity
	components.add_child(selectable)
	viewport.add_child(body)
	return entity


func _soldier_on_screen(world: Dictionary) -> Vector2:
	var camera: Camera3D = world.camera
	return camera.unproject_position((world.soldier as Node3D).global_position + Vector3(0, 1, 0))


func test_3d_click_on_a_button_keeps_the_selection() -> void:
	var world := await _world_3d()
	var selection: SelectionManager = world.selection
	await _click(_soldier_on_screen(world))
	assert_array(selection.get_selected_ids()).contains_exactly([world.soldier.entity_id])
	await _click(BUTTON_RECT.get_center())
	assert_int(pressed_count).is_equal(1)
	assert_array(selection.get_selected_ids()).contains_exactly([world.soldier.entity_id])


func test_3d_drag_from_the_world_ending_over_a_control_selects() -> void:
	var world := await _world_3d()
	var selection: SelectionManager = world.selection
	var box: ColorRect = selection.selection_box
	var soldier := _soldier_on_screen(world)
	var start := soldier - Vector2(40, 40)
	var end := Vector2(BUTTON_RECT.position.x + 20.0, soldier.y + 40.0)
	await _press(MOUSE_BUTTON_LEFT, start)
	await _move(end, MOUSE_BUTTON_MASK_LEFT)
	assert_bool(box.visible).is_true()
	assert_vector(box.size).is_equal(end - start)
	await _release_and_settle(MOUSE_BUTTON_LEFT, end)
	assert_bool(selection.is_dragging).is_false()
	assert_bool(box.visible).is_false()
	assert_int(pressed_count).is_equal(0)
	assert_array(selection.get_selected_ids()).contains_exactly([world.soldier.entity_id])


func test_3d_drag_from_a_control_does_nothing() -> void:
	var world := await _world_3d()
	var selection: SelectionManager = world.selection
	await _click(_soldier_on_screen(world))
	await _press(MOUSE_BUTTON_LEFT, BUTTON_RECT.get_center())
	await _move(Vector2(10, 10), MOUSE_BUTTON_MASK_LEFT)
	await _release_and_settle(MOUSE_BUTTON_LEFT, Vector2(10, 10))
	assert_bool(selection.is_dragging).is_false()
	assert_array(selection.get_selected_ids()).contains_exactly([world.soldier.entity_id])


func test_3d_right_click_on_a_button_issues_no_command() -> void:
	var world := await _world_3d()
	var commands := CommandManager.new()
	viewport.add_child(commands)
	await _press(MOUSE_BUTTON_RIGHT, BUTTON_RECT.get_center())
	await _release_and_settle(MOUSE_BUTTON_RIGHT, BUTTON_RECT.get_center())
	assert_int(commands.pick_count).is_equal(0)
	await _press(MOUSE_BUTTON_RIGHT, _soldier_on_screen(world) + Vector2(0, 80))
	await _release_and_settle(MOUSE_BUTTON_RIGHT, _soldier_on_screen(world) + Vector2(0, 80))
	assert_int(commands.pick_count).is_equal(1)


# --- input helpers ------------------------------------------------------------------------------------

func _click(at: Vector2) -> void:
	await _press(MOUSE_BUTTON_LEFT, at)
	await _release_and_settle(MOUSE_BUTTON_LEFT, at)


## Moves the pointer there first, as a mouse does.
func _press(button_index: MouseButton, at: Vector2) -> void:
	await _move(at, 0)
	_mouse_button(button_index, at, true)
	await _settle()


func _release(button_index: MouseButton, at: Vector2) -> void:
	_mouse_button(button_index, at, false)


func _release_and_settle(button_index: MouseButton, at: Vector2) -> void:
	_release(button_index, at)
	await _settle()


func _move(at: Vector2, mask: MouseButtonMask) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.button_mask = mask
	Input.parse_input_event(event)
	await _settle()


func _mouse_button(button_index: MouseButton, at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button_index
	event.pressed = pressed
	event.position = at
	event.global_position = at
	event.button_mask = (1 << (button_index - 1)) if pressed else 0
	Input.parse_input_event(event)


## Delivers the queued events and lets one frame run, so polling code sees them too.
func _settle() -> void:
	Input.flush_buffered_events()
	await get_tree().process_frame
