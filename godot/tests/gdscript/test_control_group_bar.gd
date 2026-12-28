extends GdUnitTestSuite
## #414: the HUD control group bar. ControlGroupBarModel follows SelectionManager.control_groups_changed
## without rendering: save, recall, centre, members dying; ControlGroupBar draws ten slots, takes clicks
## (Ctrl to save, double to centre), stops the mouse, does nothing per frame and keeps its state through a
## theme swap.

const BAR_SCENE := "res://addons/cohors/ui/control_group_bar/control_group_bar.tscn"


## Records center_on calls instead of moving.
class FakeCamera extends Node:
	var centred: Array = []

	func center_on(point: Variant) -> void:
		centred.append(point)


var viewport: SubViewport
var registry: EntityRegistry
var manager: SelectionManager
var fake_camera: FakeCamera
var combat_channel: EventChannel
var kinds := {} # entity id -> kind, read by the context's kind_of


func before_test() -> void:
	kinds.clear()
	viewport = SubViewport.new()
	viewport.size = Vector2i(800, 600)
	viewport.own_world_3d = true
	add_child(viewport)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.look_at_from_position(Vector3(0.0, 20.0, 20.0), Vector3.ZERO)
	registry = EntityRegistry.new()
	viewport.add_child(registry)
	combat_channel = EventChannel.new()
	combat_channel.warn_without_listeners = false
	manager = SelectionManager.new()
	manager.set_process(false)
	manager.combat_events = combat_channel
	viewport.add_child(manager)
	fake_camera = FakeCamera.new()
	viewport.add_child(fake_camera)
	manager.camera = fake_camera


func after_test() -> void:
	if viewport != null:
		remove_child(viewport)
		viewport.free()


func _unit(kind: StringName, position := Vector3.ZERO, health := 0) -> BaseEntity:
	var body := StaticBody3D.new()
	body.set_script(BaseEntity)
	var entity := body as Node as BaseEntity
	body.position = position
	var components := Node.new()
	components.name = "Components"
	body.add_child(components)
	var selectable := SelectableComponent.new()
	selectable.root_entity = entity
	components.add_child(selectable)
	if health > 0:
		var damageable := DamageableComponent.new()
		damageable.max_health = health
		damageable.event_channel = combat_channel
		components.add_child(damageable)
		damageable.owner = body
	viewport.add_child(body)
	kinds[entity.entity_id] = kind
	return entity


func _context(catalog: Catalog = null) -> HudContext:
	var hud: HudContext = auto_free(HudContext.new())
	hud.bind({"selection": manager, "catalog": catalog,
		"kind_of": func(id: int) -> StringName: return kinds.get(id, &"")})
	return hud


func _model(hud: HudContext = null) -> ControlGroupBarModel:
	var model := ControlGroupBarModel.new()
	assert_bool(model.bind(hud if hud != null else _context())).is_true()
	return model


func _ids(entities: Array) -> Array[int]:
	var ids: Array[int] = []
	for entity: BaseEntity in entities:
		ids.append(entity.entity_id)
	return ids


func test_bind_reads_every_group_once() -> void:
	var a := _unit(&"archer")
	var b := _unit(&"archer")
	manager.select_ids(_ids([a, b]))
	manager.save_control_group(4)
	var model := _model()
	assert_int(model.get_count(4)).is_equal(2)
	assert_str(String(model.get_kind(4))).is_equal("archer")
	assert_str(model.get_kind_name(4)).is_equal("Archer")
	assert_str(model.get_count_text(4)).is_equal("2")
	for digit in ControlGroupBarModel.DIGIT_COUNT:
		if digit != 4:
			assert_bool(model.is_empty(digit)).is_true()
			assert_str(model.get_count_text(digit)).is_empty()
	assert_bool(model.is_empty(10)).is_true()
	assert_bool(model.is_empty(-1)).is_true()


## Save: Ctrl+click saves the selection; the slot shows its count and the kind most members have.
func test_ctrl_press_saves_the_selection_and_the_slot_follows() -> void:
	var model := _model()
	var changed: Array[int] = []
	model.slot_changed.connect(func(digit: int) -> void: changed.append(digit))
	var footman := _unit(&"footman")
	var archers := [_unit(&"archer"), _unit(&"archer")]
	manager.select_ids(_ids([footman] + archers))
	assert_bool(model.press(3, false, true)).is_true()
	assert_array(changed).is_equal([3])
	assert_int(model.get_count(3)).is_equal(3)
	assert_str(String(model.get_kind(3))).is_equal("archer")
	assert_dict(model.get_breakdown(3)).is_equal({&"footman": 1, &"archer": 2})
	assert_str(model.get_tooltip(3)).is_equal(
		"Group 3: 3 (1 Footman, 2 Archer). Click: select. Double-click: centre. Ctrl+click: save the selection.")
	assert_str(model.get_tooltip(5)).is_equal("Group 5: empty. Ctrl+click: save the selection.")
	# A tie goes to the kind the group lists first.
	manager.select_ids(_ids([footman, archers[0]]))
	model.press(3, false, true)
	assert_str(String(model.get_kind(3))).is_equal("footman")


## Recall: a click selects the group; a double click centres the camera on it; an empty group changes nothing.
func test_press_recalls_and_double_press_centres() -> void:
	var a := _unit(&"archer", Vector3(-4, 0, 0))
	var b := _unit(&"archer", Vector3(4, 0, 2))
	manager.select_ids(_ids([a, b]))
	manager.save_control_group(1)
	manager.clear_selection()
	var model := _model()
	assert_bool(model.press(1)).is_true()
	assert_array(manager.get_selected_ids()).is_equal(_ids([a, b]))
	assert_array(fake_camera.centred).is_empty()
	assert_bool(model.press(1, true)).is_true()
	assert_array(fake_camera.centred).is_equal([Vector3(0, 0, 1)])
	manager.clear_selection()
	assert_bool(model.press(2)).is_false()
	assert_array(manager.get_selected_ids()).is_empty()
	assert_bool(model.press(10)).is_false()


## Members dying: a member freed or queued for deletion leaves the slot at once; the last one empties it.
func test_members_dying_leave_the_slot() -> void:
	var a := _unit(&"footman")
	var b := _unit(&"archer")
	var c := _unit(&"archer")
	manager.select_ids(_ids([a, b, c]))
	manager.save_control_group(7)
	var model := _model()
	var changed: Array[int] = []
	model.slot_changed.connect(func(digit: int) -> void: changed.append(digit))
	b.free()
	assert_int(model.get_count(7)).is_equal(2)
	assert_dict(model.get_breakdown(7)).is_equal({&"footman": 1, &"archer": 1})
	assert_str(String(model.get_kind(7))).is_equal("footman")
	a.queue_free()
	await get_tree().process_frame
	assert_int(model.get_count(7)).is_equal(1)
	assert_str(String(model.get_kind(7))).is_equal("archer")
	c.free()
	assert_bool(model.is_empty(7)).is_true()
	assert_str(String(model.get_kind(7))).is_empty()
	assert_array(changed).is_equal([7, 7, 7])


## A member killed while its Node stays in the tree (a death animation) leaves the slot through the real
## SelectionManager signal (combat_events' ENTITY_DESTROYED): the model and the drawn slot, and both stay right
## after a rebind.
func test_a_member_killed_in_the_tree_leaves_the_slot() -> void:
	var a := _unit(&"footman", Vector3.ZERO, 10)
	var b := _unit(&"archer", Vector3.ZERO, 10)
	manager.select_ids(_ids([a, b]))
	manager.save_control_group(4)
	var bar := _bar(_context())
	assert_str(_slot_text(bar.get_slot(4))).is_equal("2 Footman")
	var model := _model()
	var relayed: Array[int] = []
	manager.control_groups_changed.connect(func(digit: int) -> void: relayed.append(digit))
	var changed: Array[int] = []
	model.slot_changed.connect(func(digit: int) -> void: changed.append(digit))
	var damageable := b.get_component(DamageableComponent) as DamageableComponent
	assert_int(damageable.apply_damage(50)).is_greater(0)
	assert_bool(damageable.is_alive()).is_false()
	assert_bool(b.is_inside_tree()).is_true()
	assert_array(relayed).is_equal([4])
	assert_array(changed).is_equal([4])
	assert_int(model.get_count(4)).is_equal(1)
	assert_dict(model.get_breakdown(4)).is_equal({&"footman": 1})
	assert_str(_slot_text(bar.get_slot(4))).is_equal("1 Footman")
	assert_str(bar.get_slot(4).tooltip_text).starts_with("Group 4: 1 (1 Footman)")
	# A fresh bind reads the group again: the dead member is still out.
	var rebound := _model()
	assert_int(rebound.get_count(4)).is_equal(1)
	assert_array(manager.get_control_group(4)).is_equal(_ids([a]))
	bar.rebind()
	assert_str(_slot_text(bar.get_slot(4))).is_equal("1 Footman")


## Without combat_events, a dead member (a DamageableComponent that is not alive) is still never live: only the
## read filter keeps it out (the manager hears no ENTITY_DESTROYED here).
func test_a_dead_member_is_not_live_without_combat_events() -> void:
	combat_channel.unsubscribe(manager._on_combat_event)
	manager.combat_events = null
	var a := _unit(&"footman", Vector3.ZERO, 10)
	var b := _unit(&"archer", Vector3.ZERO, 10)
	manager.select_ids(_ids([a, b]))
	manager.save_control_group(2)
	(b.get_component(DamageableComponent) as DamageableComponent).apply_damage(50)
	assert_int(_model().get_count(2)).is_equal(1)
	assert_array(manager.get_control_group(2)).is_equal(_ids([a]))


## A member that changes team (OWNERSHIP_CHANGED) leaves the slot too.
func test_a_converted_member_leaves_the_slot() -> void:
	var ownership := EventChannel.new()
	ownership.domain = &"ownership"
	ownership.warn_without_listeners = false
	manager.ownership_events = ownership
	ownership.subscribe(manager._on_ownership_event)
	var a := _unit(&"footman")
	var b := _unit(&"footman")
	manager.select_ids(_ids([a, b]))
	manager.save_control_group(2)
	var model := _model()
	b.team = 1
	ownership.emit(GameEvent.create(GameEvents.OWNERSHIP_CHANGED, b.entity_id, EntityId.INVALID, null, {"previous_owner": 0, "new_owner": 1, "tick": 1, "revision": 1}))
	assert_int(model.get_count(2)).is_equal(1)


## Kinds without kind_of: the catalog entry whose scene made the member; its icon and display name.
func test_kind_icon_and_name_come_from_the_catalog() -> void:
	var scene_path := "res://tests/fixtures/control_group_member.tscn"
	var entry := CatalogEntry.new()
	entry.id = &"knight"
	entry.display_name = "Sir Knight"
	entry.icon = PlaceholderTexture2D.new()
	entry.scene = PackedScene.new()
	entry.scene.take_over_path(scene_path)
	var catalog := Catalog.new()
	catalog.entries = [entry]
	var knight := _unit(&"")
	knight.scene_file_path = scene_path
	manager.select_ids(_ids([knight]))
	manager.save_control_group(9)
	var model := _model(_context(catalog))
	assert_str(String(model.get_kind(9))).is_equal("knight")
	assert_str(model.get_kind_name(9)).is_equal("Sir Knight")
	assert_object(model.get_icon(9)).is_same(entry.icon)
	assert_object(model.get_icon(8)).is_null()


func test_a_context_without_a_selection_warns_and_does_not_fail() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	var model := ControlGroupBarModel.new()
	assert_bool(model.bind(hud)).is_false()
	assert_int(hud.warnings.size()).is_equal(1)
	assert_str(hud.warnings[0]).contains("ControlGroupBar").contains("selection")
	assert_bool(model.is_empty(1)).is_true()
	assert_bool(model.press(1)).is_false()
	assert_bool(model.press(1, false, true)).is_false()
	# A second bind warns no more.
	model.bind(hud)
	assert_int(hud.warnings.size()).is_equal(1)


func test_release_stops_following_the_groups() -> void:
	var model := _model()
	var a := _unit(&"footman")
	manager.select_ids(_ids([a]))
	model.release()
	manager.save_control_group(1)
	assert_bool(model.is_empty(1)).is_true()
	assert_bool(manager.control_groups_changed.is_connected(model._on_control_groups_changed)).is_false()


func _bar(hud: HudContext) -> ControlGroupBar:
	var bar: ControlGroupBar = (load(BAR_SCENE) as PackedScene).instantiate()
	hud.add_child(bar)
	if not hud.is_inside_tree():
		add_child(hud)
	return bar


func _click(slot: Control, double_click := false, ctrl := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.double_click = double_click
	event.ctrl_pressed = ctrl
	slot.gui_input.emit(event)


func _count_label(slot: Control) -> Label:
	return slot.get_node(^"Count") as Label


## "2 Footman": the count, then the kind's name when the slot shows it (no icon).
func _slot_text(slot: Control) -> String:
	var kind := slot.get_node(^"Kind") as Label
	var count := _count_label(slot).text
	return "%s %s" % [count, kind.text] if kind.visible else count


func test_the_bar_draws_ten_slots_in_keyboard_order_and_takes_clicks() -> void:
	var bar := _bar(_context())
	assert_int(bar.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	var row := bar.get_node(^"Slots")
	assert_int(row.get_child_count()).is_equal(10)
	var digits: Array[String] = []
	for slot in row.get_children():
		digits.append((slot.get_node(^"Digit") as Label).text)
		assert_int((slot as Control).mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	assert_array(digits).is_equal(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])
	var slot := bar.get_slot(2)
	assert_str(String(slot.theme_type_variation)).is_equal(String(ControlGroupBar.EMPTY_VARIATION))
	assert_str(_count_label(slot).text).is_empty()
	# Ctrl+click saves, the slot draws the group; a click recalls; a double click centres.
	var a := _unit(&"footman", Vector3(2, 0, 0))
	var b := _unit(&"footman", Vector3(4, 0, 0))
	manager.select_ids(_ids([a, b]))
	_click(slot, false, true)
	assert_str(_slot_text(slot)).is_equal("2 Footman")
	assert_str(String(slot.theme_type_variation)).is_equal(String(ControlGroupBar.SLOT_VARIATION))
	assert_str(slot.tooltip_text).starts_with("Group 2: 2 (2 Footman)")
	manager.clear_selection()
	_click(slot)
	assert_array(manager.get_selected_ids()).is_equal(_ids([a, b]))
	_click(slot, true)
	assert_array(fake_camera.centred).is_equal([Vector3(3, 0, 0)])
	# A member dies: the slot redraws; the last one empties it.
	a.free()
	assert_str(_slot_text(slot)).is_equal("1 Footman")
	b.free()
	assert_str(_count_label(slot).text).is_empty()
	assert_str(String(slot.theme_type_variation)).is_equal(String(ControlGroupBar.EMPTY_VARIATION))


func test_a_kind_with_an_icon_shows_the_icon_and_the_count_alone() -> void:
	var entry := CatalogEntry.new()
	entry.id = &"footman"
	entry.icon = PlaceholderTexture2D.new()
	var catalog := Catalog.new()
	catalog.entries = [entry]
	var bar := _bar(_context(catalog))
	manager.select_ids(_ids([_unit(&"footman")]))
	manager.save_control_group(1)
	var slot := bar.get_slot(1)
	assert_str(_count_label(slot).text).is_equal("1")
	var icon := slot.get_node(^"Icon") as TextureRect
	assert_object(icon.texture).is_same(entry.icon)
	assert_bool(icon.visible).is_true()
	assert_bool((bar.get_slot(5).get_node(^"Icon") as TextureRect).visible).is_false()


func test_hide_empty_hides_the_empty_slots() -> void:
	var hud := _context()
	var bar: ControlGroupBar = (load(BAR_SCENE) as PackedScene).instantiate()
	bar.hide_empty = true
	hud.add_child(bar)
	add_child(hud)
	assert_bool(bar.get_slot(1).visible).is_false()
	manager.select_ids(_ids([_unit(&"footman")]))
	manager.save_control_group(1)
	assert_bool(bar.get_slot(1).visible).is_true()


## A game binds in its own _ready, after the bar's: no warning when bind() comes in the same frame.
func test_a_bind_later_in_the_frame_gives_no_warning() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	var bar := _bar(hud)
	manager.select_ids(_ids([_unit(&"footman")]))
	manager.save_control_group(6)
	hud.bind({"selection": manager})
	await get_tree().process_frame
	assert_array(Array(hud.warnings)).is_empty()
	assert_str(_slot_text(bar.get_slot(6))).is_equal("1 Unit")


## A theme swap changes the look and nothing else: the same texts and variations.
func test_a_theme_swap_keeps_the_state() -> void:
	var hud := _context()
	var bar := _bar(hud)
	manager.select_ids(_ids([_unit(&"footman")]))
	manager.save_control_group(1)
	var snapshot := func() -> Array:
		var state := []
		for digit in 10:
			var slot := bar.get_slot(digit)
			state.append([_count_label(slot).text, slot.tooltip_text, slot.theme_type_variation])
		return state
	var start: Array = snapshot.call()
	var other := Theme.new()
	other.set_color(&"font_color", &"Label", Color.RED)
	hud.theme = other
	await get_tree().process_frame
	assert_array(snapshot.call()).is_equal(start)
	assert_that((bar.get_slot(1).get_node(^"Digit") as Label).get_theme_color(&"font_color")).is_equal(Color.RED)


## The bar does no work per frame and allocates no objects to show a group's change.
func test_no_per_frame_work_or_allocation() -> void:
	var bar := _bar(_context())
	var a := _unit(&"footman")
	var b := _unit(&"archer")
	await get_tree().process_frame
	assert_bool(bar.is_processing()).is_false()
	assert_bool(bar.is_physics_processing()).is_false()
	var one := _ids([a])
	var two := _ids([a, b])
	manager.select_ids(one)
	manager.save_control_group(1)
	# One round first: what the first change creates once (lazily) is not per change.
	manager.control_groups.save(1, two)
	manager.control_groups.save(1, one)
	for i in 30:
		await get_tree().process_frame
	var nodes := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var resources := Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	var objects := Performance.get_monitor(Performance.OBJECT_COUNT)
	for i in 200:
		manager.control_groups.save(1, two)
		manager.control_groups.save(1, one)
	# Read every count before the first assert: an assert creates objects of its own.
	var nodes_after := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var resources_after := Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	var objects_after := Performance.get_monitor(Performance.OBJECT_COUNT)
	assert_float(nodes_after).is_equal(nodes)
	assert_float(resources_after).is_less_equal(resources)
	assert_float(objects_after).is_less_equal(objects)
	assert_str(_slot_text(bar.get_slot(1))).is_equal("1 Footman")


## Why `label` does not draw its text inside `box` (review of #541), or "" when it does: its rect is inside the
## box, and the text needs no more room than the label has. One line must be no wider than the label; wrapped
## text must show every line with every word no wider than the label. A label that trims with an ellipsis
## fits by construction; clip_text cuts letters off, so it does not count.
func _overflow(label: Label, box: Control) -> String:
	if not box.get_global_rect().grow(0.5).encloses(label.get_global_rect()):
		return "%s %s is not inside %s" % [label.name, label.get_global_rect(), box.get_global_rect()]
	var font := label.get_theme_font(&"font")
	var font_size := label.get_theme_font_size(&"font_size")
	var trims := label.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING
	var width := func(text: String) -> float:
		return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if label.autowrap_mode == TextServer.AUTOWRAP_OFF:
		if trims or width.call(label.text) <= label.size.x:
			return ""
		return "\"%s\" is %.0f px wide in a %.0f px label" % [label.text, width.call(label.text), label.size.x]
	for word in label.text.split(" ", false):
		if width.call(word) > label.size.x and not trims:
			return "\"%s\" is %.0f px wide in a %.0f px label" % [word, width.call(word), label.size.x]
	if label.get_line_count() > label.get_visible_line_count() and not trims:
		return "%d lines, %d visible" % [label.get_line_count(), label.get_visible_line_count()]
	return ""


## Review of #541: a kind without an icon ("1 Barracks" spilled past both borders). The count and the kind's
## name, however long, stay inside the slot.
func test_the_count_and_a_long_kind_name_stay_inside_the_slot() -> void:
	var bar := _bar(_context())
	manager.select_ids(_ids([_unit(&"barracks"), _unit(&"barracks")]))
	manager.save_control_group(1)
	manager.select_ids(_ids([_unit(&"siege_workshop_of_the_north")]))
	manager.save_control_group(2)
	manager.select_ids(_ids(range(12).map(func(_i: int) -> BaseEntity: return _unit(&"footman"))))
	manager.save_control_group(3)
	await get_tree().process_frame
	await get_tree().process_frame
	for digit in [1, 2, 3]:
		var slot := bar.get_slot(digit)
		var kind := slot.get_node(^"Kind") as Label
		assert_bool(kind.visible).is_true()
		for label: Label in [_count_label(slot), kind, slot.get_node(^"Digit") as Label]:
			assert_str(_overflow(label, slot)).override_failure_message("slot %d: %s" % [digit, _overflow(label, slot)]).is_empty()
	assert_str(_slot_text(bar.get_slot(2))).is_equal("1 Siege Workshop Of The North")
	assert_str(_slot_text(bar.get_slot(3))).is_equal("12 Footman")
