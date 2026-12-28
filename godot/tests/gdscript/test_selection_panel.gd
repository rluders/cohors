extends GdUnitTestSuite
## #413: the HUD selection panel. SelectionPanelModel follows the selection through selection_changed, health and
## shields through the combat channel and orders through the orders channel, without rendering: single, multi
## and overflow (grouped) layouts, narrowing and removing through SelectionManager.select_ids, and units that
## die or leave while selected. SelectionPanel draws it, stops the mouse, does nothing per frame and keeps its
## state through a theme swap.

const PANEL_SCENE := "res://addons/cohors/ui/selection_panel/selection_panel.tscn"
const TEAM := 0
const SWORDSMAN := &"swordsman"
const ARCHER := &"archer"

## Everything a test builds lives here, so after_test frees it in one call.
var world: Node
var registry: EntityRegistry
var selection: SelectionManager
var combat: EventChannel
var orders: EventChannel
var catalog: Catalog
var kinds := {} # EntityId -> kind


## A minimal entity (entity_id, team, Components) the SelectionManager can select.
class Unit extends Node:
	var entity_id := EntityId.INVALID
	var team := 0
	var health: DamageableComponent
	var shield: ShieldComponent
	var attack: AttackComponent


func before_test() -> void:
	kinds.clear()
	world = Node.new()
	add_child(world)
	registry = EntityRegistry.new()
	world.add_child(registry)
	selection = SelectionManager.new()
	selection.team = TEAM
	world.add_child(selection)
	combat = EventChannel.new()
	combat.domain = &"combat"
	combat.warn_without_listeners = false
	orders = EventChannel.new()
	orders.domain = &"orders"
	orders.warn_without_listeners = false
	catalog = Catalog.new()
	var swordsman := CatalogEntry.new()
	swordsman.id = SWORDSMAN
	swordsman.display_name = "Swordsman"
	swordsman.icon = PlaceholderTexture2D.new()
	var archer := CatalogEntry.new()
	archer.id = ARCHER
	catalog.entries = [swordsman, archer]


func after_test() -> void:
	world.free()


func _unit(kind: StringName, hp := 40, shield := 0, stance := -1, team := TEAM) -> Unit:
	var unit := Unit.new()
	unit.team = team
	unit.entity_id = registry.register(unit)
	kinds[unit.entity_id] = kind
	var components := Node.new()
	components.name = "Components"
	unit.add_child(components)
	var selectable := SelectableComponent.new()
	selectable.root_entity = unit
	components.add_child(selectable)
	unit.health = DamageableComponent.new()
	unit.health.max_health = hp
	unit.health.event_channel = combat
	components.add_child(unit.health)
	unit.health.owner = unit
	if shield > 0:
		unit.shield = ShieldComponent.new()
		unit.shield.max_shield = shield
		unit.shield.auto_step = false
		components.add_child(unit.shield)
		unit.shield.owner = unit
	if stance >= 0:
		unit.attack = AttackComponent.new()
		unit.attack.auto_step = false
		unit.attack.stance = stance as UnitStances.Stance
		components.add_child(unit.attack)
		unit.attack.owner = unit
	world.add_child(unit)
	return unit


func _context() -> HudContext:
	var hud := HudContext.new()
	world.add_child(hud)
	hud.bind({"selection": selection, "combat_channel": combat, "orders_channel": orders, "local_team": TEAM,
		"catalog": catalog, "kind_of": func(id: int) -> StringName: return kinds.get(id, &"")})
	return hud


func _model(max_cards := 12) -> SelectionPanelModel:
	var model := SelectionPanelModel.new()
	assert_bool(model.bind(_context(), max_cards)).is_true()
	return model


func _select(units: Array) -> void:
	var ids: Array[int] = []
	for unit: Unit in units:
		ids.append(unit.entity_id)
	selection.select_ids(ids)


func _issue(command: StringName, recipients: Array, target := EntityId.INVALID) -> void:
	var ids: Array[int] = []
	for unit: Unit in recipients:
		ids.append(unit.entity_id)
	orders.emit(GameEvent.create(GameEvents.ORDER_ISSUED, ids[0], target, null, {"command": command, "recipients": ids}))


func test_one_unit_shows_its_name_icon_bars_stance_order_and_target() -> void:
	var unit := _unit(SWORDSMAN, 40, 30, UnitStances.Stance.HOLD)
	var enemy := _unit(ARCHER, 20, 0, -1, TEAM + 1)
	var model := _model()
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.EMPTY)
	_select([unit])
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.SINGLE)
	assert_int(model.card_count()).is_equal(1)
	assert_str(model.get_card_name(0)).is_equal("Swordsman")
	assert_object(model.get_card_icon(0)).is_same(catalog.get_entry(SWORDSMAN).icon)
	assert_str(model.get_health_text(0)).is_equal("40 / 40")
	assert_bool(model.has_shield(0)).is_true()
	assert_str(model.get_shield_text(0)).is_equal("30 / 30")
	assert_str(model.get_stance_text(0)).is_equal("hold")
	assert_str(model.get_order_text(0)).is_empty()
	assert_str(model.get_target_text(0)).is_empty()
	# An order with a target; a catalog entry without a display name shows its kind, capitalized.
	_issue(Command.ATTACK, [unit], enemy.entity_id)
	assert_str(model.get_order_text(0)).is_equal("attack")
	assert_int(model.get_target(0)).is_equal(enemy.entity_id)
	assert_str(model.get_target_text(0)).is_equal("Archer")
	# The target it picks on its own wins over its order's.
	var other := _unit(SWORDSMAN, 20, 0, -1, TEAM + 1)
	unit.attack.follow_acquisition(UnitStances.Action.IDLE, other, Vector2.ZERO)
	assert_int(model.get_target(0)).is_equal(other.entity_id)
	assert_str(model.get_target_text(0)).is_equal("Swordsman")
	unit.attack.follow_acquisition(UnitStances.Action.IDLE, null, Vector2.ZERO)
	assert_int(model.get_target(0)).is_equal(enemy.entity_id)
	# The order ends: no order, no target.
	orders.emit(GameEvent.create(GameEvents.ORDER_COMPLETED, unit.entity_id))
	assert_str(model.get_order_text(0)).is_empty()
	assert_int(model.get_target(0)).is_equal(EntityId.INVALID)


func test_combat_events_update_the_bars_of_the_shown_units_only() -> void:
	var unit := _unit(SWORDSMAN, 40, 10)
	var other := _unit(SWORDSMAN, 40)
	var model := _model()
	_select([unit])
	var changed: Array[int] = []
	model.card_changed.connect(func(index: int) -> void: changed.append(index))
	other.health.apply_damage(5)
	assert_array(changed).is_empty()
	# 15 damage: the shield takes 10 (DAMAGE_ABSORBED, SHIELD_BROKEN), health 5 (DAMAGE_APPLIED).
	unit.health.apply_damage(15)
	assert_array(changed).is_not_empty()
	assert_str(model.get_shield_text(0)).is_equal("0 / 10")
	assert_str(model.get_health_text(0)).is_equal("35 / 40")
	unit.health.set_max_health(80, DamageableComponent.MaxHealthPolicy.KEEP_AMOUNT)
	assert_str(model.get_health_text(0)).is_equal("35 / 80")


func test_several_units_show_one_card_each_grouped_by_kind() -> void:
	var a := _unit(SWORDSMAN)
	var b := _unit(ARCHER)
	var c := _unit(SWORDSMAN)
	var d := _unit(ARCHER)
	var e := _unit(SWORDSMAN)
	var model := _model()
	var rebuilt := [0]
	model.layout_changed.connect(func() -> void: rebuilt[0] += 1)
	_select([a, b, c, d, e])
	assert_int(rebuilt[0]).is_equal(1)
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.MULTI)
	assert_int(model.card_count()).is_equal(5)
	var shown: Array[int] = []
	var shown_kinds: Array[StringName] = []
	for i in model.card_count():
		assert_int(model.get_card_count(i)).is_equal(1)
		shown.append(model.get_card_ids(i)[0])
		shown_kinds.append(model.get_card_kind(i))
	# Kinds in the order the selection first lists them, units in selection order.
	assert_array(shown).is_equal([a.entity_id, c.entity_id, e.entity_id, b.entity_id, d.entity_id])
	assert_array(shown_kinds).is_equal([SWORDSMAN, SWORDSMAN, SWORDSMAN, ARCHER, ARCHER])
	assert_int(model.card_of(d.entity_id)).is_equal(4)
	assert_int(model.get_hidden_count()).is_equal(0)


func test_more_units_than_fit_collapse_into_one_card_per_kind_with_a_count() -> void:
	var units := []
	for i in 3:
		units.append(_unit(SWORDSMAN, 40))
	for i in 2:
		units.append(_unit(ARCHER, 20))
	var model := _model(4)
	_select(units)
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.GROUPED)
	assert_int(model.card_count()).is_equal(2)
	assert_str(String(model.get_card_kind(0))).is_equal(String(SWORDSMAN))
	assert_int(model.get_card_count(0)).is_equal(3)
	assert_int(model.get_card_count(1)).is_equal(2)
	assert_int(model.get_max_health(0)).is_equal(120)
	(units[0] as Unit).health.apply_damage(10)
	assert_str(model.get_health_text(0)).is_equal("110 / 120")
	# Even the kinds do not fit: the rest are counted.
	var one := _model(1)
	assert_int(one.get_layout()).is_equal(SelectionPanelModel.Layout.GROUPED)
	assert_int(one.card_count()).is_equal(1)
	assert_int(one.get_hidden_count()).is_equal(2)


func test_clicks_narrow_and_remove_through_select_ids() -> void:
	var a := _unit(SWORDSMAN)
	var b := _unit(ARCHER)
	var c := _unit(SWORDSMAN)
	var model := _model()
	_select([a, b, c])
	var changes := [0]
	selection.selection_changed.connect(func(_ids: Array[int]) -> void: changes[0] += 1)
	# Ctrl-click: only the card's kind.
	model.press_card(model.card_of(c.entity_id), false, true)
	assert_array(selection.get_selected_ids()).is_equal([a.entity_id, c.entity_id])
	# Shift-click: the card's unit leaves.
	model.press_card(model.card_of(a.entity_id), true)
	assert_array(selection.get_selected_ids()).is_equal([c.entity_id])
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.SINGLE)
	_select([a, b, c])
	# A click: only that unit.
	model.press_card(model.card_of(b.entity_id))
	assert_array(selection.get_selected_ids()).is_equal([b.entity_id])
	assert_int(changes[0]).is_equal(4)
	# An unknown card changes nothing.
	assert_array(model.press_card(5)).is_empty()
	assert_int(changes[0]).is_equal(4)


func test_a_grouped_card_selects_or_removes_its_kind() -> void:
	var a := _unit(SWORDSMAN)
	var b := _unit(ARCHER)
	var c := _unit(SWORDSMAN)
	var model := _model(2)
	_select([a, b, c])
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.GROUPED)
	model.press_card(1, true)
	assert_array(selection.get_selected_ids()).is_equal([a.entity_id, c.entity_id])
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.MULTI)
	_select([a, b, c])
	model.press_card(0)
	assert_array(selection.get_selected_ids()).is_equal([a.entity_id, c.entity_id])


## A selected unit is destroyed while its node stays (a wreck): its card goes, its connections go, nobody keeps it
## as a target, and it does not come back while the selection still lists it.
func test_a_unit_destroyed_while_selected_leaves_the_panel() -> void:
	var a := _unit(SWORDSMAN, 40, 0, UnitStances.Stance.AGGRESSIVE)
	var b := _unit(ARCHER, 20, 0, UnitStances.Stance.AGGRESSIVE)
	var model := _model()
	_select([a, b])
	_issue(Command.ATTACK, [a], b.entity_id)
	b.attack.follow_acquisition(UnitStances.Action.IDLE, a, Vector2.ZERO)
	assert_int(b.attack.target_acquired.get_connections().size()).is_equal(1)
	var rebuilt := [0]
	model.layout_changed.connect(func() -> void: rebuilt[0] += 1)
	b.health.apply_damage(20)
	assert_bool(b.health.is_alive()).is_false()
	assert_int(rebuilt[0]).is_equal(1)
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.SINGLE)
	assert_array(model.get_ids()).is_equal([a.entity_id])
	assert_int(model.card_of(b.entity_id)).is_equal(-1)
	assert_int(b.attack.target_acquired.get_connections().size()).is_equal(0)
	assert_str(model.get_order_text(0)).is_equal("attack")
	assert_int(model.get_target(0)).is_equal(EntityId.INVALID)
	# The SelectionManager still lists it (its node is in the tree): it stays out.
	assert_bool(selection.is_selected(b.entity_id)).is_true()
	_select([a, b])
	assert_array(model.get_ids()).is_equal([a.entity_id])
	# Then the last one dies: nothing to show.
	a.health.apply_damage(40)
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.EMPTY)
	assert_int(model.card_count()).is_equal(0)


## A selected unit is freed (despawned): the selection drops it, the panel follows and releases it, and its order
## goes at the next selection change.
func test_a_freed_unit_leaves_the_panel_and_its_order_is_released() -> void:
	var a := _unit(SWORDSMAN, 40, 0, UnitStances.Stance.HOLD)
	var b := _unit(ARCHER)
	var model := _model()
	_select([a, b])
	_issue(Command.MOVE, [a, b])
	var attack := a.attack
	var freed := a.entity_id
	a.free()
	assert_array(model.get_ids()).is_equal([b.entity_id])
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.SINGLE)
	assert_str(model.get_order_text(0)).is_equal("move")
	assert_bool(is_instance_valid(attack)).is_false()
	assert_str(model.get_order_of(freed)).override_failure_message("the freed unit's order is kept").is_empty()
	# A target that is freed is no target.
	var c := _unit(SWORDSMAN)
	_issue(Command.ATTACK, [b], c.entity_id)
	assert_int(model.get_target(0)).is_equal(c.entity_id)
	c.free()
	assert_int(model.get_target(0)).is_equal(EntityId.INVALID)
	assert_str(model.get_target_text(0)).is_empty()


func test_orders_given_before_the_selection_show_and_other_teams_are_ignored() -> void:
	var a := _unit(SWORDSMAN)
	var enemy := _unit(ARCHER, 20, 0, -1, TEAM + 1)
	var hud := _context()
	hud.bind({"team_of": func(id: int) -> int: return TEAM + 1 if id == enemy.entity_id else TEAM})
	var model := SelectionPanelModel.new()
	model.bind(hud)
	_issue(Command.ATTACK, [a], enemy.entity_id)
	_issue(Command.MOVE, [enemy])
	_select([a])
	assert_str(model.get_order_text(0)).is_equal("attack")
	assert_str(model.get_order_of(enemy.entity_id)).is_empty()
	orders.emit(GameEvent.create(GameEvents.ORDER_CANCELLED, a.entity_id, EntityId.INVALID, null, {"reason": "replaced"}))
	assert_str(model.get_order_text(0)).is_empty()


func test_kinds_come_from_the_catalog_scene_or_the_default() -> void:
	var made := _unit(&"")
	var scene := PackedScene.new()
	scene.resource_path = "res://tests/fixtures/hud_archer.tscn"
	(catalog.entries[1] as CatalogEntry).scene = scene
	made.scene_file_path = scene.resource_path
	var loose := _unit(&"")
	loose.scene_file_path = "res://units/catapult.tscn"
	var plain := _unit(&"")
	var model := _model()
	_select([made, loose, plain])
	assert_array([model.get_card_kind(0), model.get_card_kind(1), model.get_card_kind(2)]).is_equal(
		[ARCHER, &"catapult", SelectionPanelModel.DEFAULT_KIND])
	assert_str(model.get_card_name(1)).is_equal("Catapult")
	assert_object(model.get_card_icon(1)).is_null()


func test_a_context_without_modules_warns_and_shows_nothing() -> void:
	var hud: HudContext = auto_free(HudContext.new())
	var model := SelectionPanelModel.new()
	assert_bool(model.bind(hud)).is_false()
	assert_int(hud.warnings.size()).is_equal(2)
	assert_str(hud.warnings[0]).contains("SelectionPanel").contains("selection")
	assert_str(hud.warnings[1]).contains("SelectionPanel").contains("combat_channel")
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.EMPTY)
	assert_array(model.press_card(0)).is_empty()


func test_release_and_rebind_stop_the_old_sources() -> void:
	var a := _unit(SWORDSMAN, 40, 0, UnitStances.Stance.HOLD)
	var model := _model()
	var hud := model.context
	_select([a])
	model.release()
	assert_int(combat.subscriber_count()).is_equal(0)
	assert_int(orders.subscriber_count()).is_equal(0)
	assert_int(a.attack.target_acquired.get_connections().size()).is_equal(0)
	assert_bool(selection.selection_changed.is_connected(model._on_selection_changed)).is_false()
	model.bind(hud)
	model.bind(hud)
	assert_int(combat.subscriber_count()).is_equal(1)
	assert_int(a.attack.target_acquired.get_connections().size()).is_equal(1)
	assert_int(model.get_layout()).is_equal(SelectionPanelModel.Layout.SINGLE)


func _panel(hud: HudContext, max_cards := 12) -> SelectionPanel:
	var panel: SelectionPanel = (load(PANEL_SCENE) as PackedScene).instantiate()
	panel.max_cards = max_cards
	hud.add_child(panel)
	if not hud.is_inside_tree():
		world.add_child(hud)
	return panel


func _label(node: Node, path: NodePath) -> Label:
	return node.get_node(path) as Label


func _click(card: Control, shift := false, ctrl := false) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.shift_pressed = shift
	press.ctrl_pressed = ctrl
	card.gui_input.emit(press)


func test_the_panel_draws_the_layouts_and_hides_when_nothing_is_selected() -> void:
	var a := _unit(SWORDSMAN, 40, 0, UnitStances.Stance.DEFENSIVE)
	var b := _unit(ARCHER)
	var c := _unit(ARCHER)
	var panel := _panel(_context(), 2)
	assert_int(panel.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	assert_bool(panel.visible).is_false()
	_select([a])
	assert_bool(panel.visible).is_true()
	assert_bool(panel.get_node(^"Box/Single").visible).is_true()
	assert_bool(panel.get_node(^"Box/Grid").visible).is_false()
	assert_str(_label(panel, ^"Box/Single/Info/Name").text).is_equal("Swordsman")
	assert_str(_label(panel, ^"Box/Single/Info/HealthText").text).is_equal("40 / 40")
	assert_bool(panel.get_node(^"Box/Single/Info/Shield").visible).is_false()
	assert_str(_label(panel, ^"Box/Single/Info/Stance").text).is_equal("stance: defensive")
	assert_bool(_label(panel, ^"Box/Single/Info/Order").visible).is_false()
	_issue(Command.MOVE, [a])
	assert_str(_label(panel, ^"Box/Single/Info/Order").text).is_equal("order: move")
	a.health.apply_damage(10)
	assert_float((panel.get_node(^"Box/Single/Info/Health") as ProgressBar).value).is_equal_approx(0.75, 0.001)
	# Two units: two cards; the swordsman's card has its icon, the archer's its name.
	_select([a, b])
	assert_bool(panel.get_node(^"Box/Single").visible).is_false()
	assert_bool(panel.get_node(^"Box/Grid").visible).is_true()
	assert_bool(panel.get_card(0).get_node(^"Box/Icon").visible).is_true()
	assert_str(_label(panel.get_card(1), ^"Box/Name").text).is_equal("Arc")
	assert_bool(_label(panel.get_card(0), ^"Box/Count").visible).is_false()
	assert_str(panel.get_card(0).tooltip_text).is_equal("Swordsman: 30 / 40")
	assert_int(panel.get_card(0).mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	# Three: more than fit, one card per kind with its count.
	_select([a, b, c])
	assert_str(_label(panel.get_card(1), ^"Box/Count").text).is_equal("x2")
	assert_bool(_label(panel.get_card(1), ^"Box/Count").visible).is_true()
	assert_object(panel.get_card(2)).is_null()
	selection.clear_selection()
	assert_bool(panel.visible).is_false()


func test_card_clicks_change_the_selection() -> void:
	var a := _unit(SWORDSMAN)
	var b := _unit(ARCHER)
	var c := _unit(SWORDSMAN)
	var panel := _panel(_context())
	_select([a, b, c])
	_click(panel.get_card(panel.model.card_of(b.entity_id)), true)
	assert_array(selection.get_selected_ids()).is_equal([a.entity_id, c.entity_id])
	_select([a, b, c])
	_click(panel.get_card(panel.model.card_of(a.entity_id)), false, true)
	assert_array(selection.get_selected_ids()).is_equal([a.entity_id, c.entity_id])
	_click(panel.get_card(panel.model.card_of(c.entity_id)))
	assert_array(selection.get_selected_ids()).is_equal([c.entity_id])
	assert_bool(panel.get_node(^"Box/Single").visible).is_true()


## The panel is drawing a unit when it dies: it shows the rest, and nothing once none is left.
func test_the_panel_drops_a_unit_that_dies_while_shown() -> void:
	var a := _unit(SWORDSMAN)
	var b := _unit(ARCHER, 20)
	var panel := _panel(_context())
	_select([b])
	b.health.apply_damage(20)
	assert_bool(panel.visible).is_false()
	_select([a, b])
	assert_bool(panel.get_node(^"Box/Single").visible).is_true()
	assert_str(_label(panel, ^"Box/Single/Info/Name").text).is_equal("Swordsman")


func test_a_bind_later_in_the_frame_gives_no_warning() -> void:
	var a := _unit(SWORDSMAN)
	var hud := HudContext.new()
	var panel := _panel(hud)
	hud.bind({"selection": selection, "combat_channel": combat, "catalog": catalog,
		"kind_of": func(id: int) -> StringName: return kinds.get(id, &"")})
	await get_tree().process_frame
	assert_array(Array(hud.warnings)).is_empty()
	_select([a])
	assert_str(_label(panel, ^"Box/Single/Info/Name").text).is_equal("Swordsman")


## A theme swap changes the look and nothing else: the same layout, texts and bars.
func test_a_theme_swap_keeps_the_state() -> void:
	var a := _unit(SWORDSMAN, 40, 20)
	var hud := _context()
	var panel := _panel(hud)
	_select([a])
	a.health.apply_damage(25)
	var name_label := _label(panel, ^"Box/Single/Info/Name")
	var before := [name_label.text, _label(panel, ^"Box/Single/Info/HealthText").text,
		_label(panel, ^"Box/Single/Info/ShieldText").text, (panel.get_node(^"Box/Single/Info/Health") as ProgressBar).value]
	var other := Theme.new()
	other.set_color(&"font_color", &"Label", Color.RED)
	hud.theme = other
	await get_tree().process_frame
	var after := [name_label.text, _label(panel, ^"Box/Single/Info/HealthText").text,
		_label(panel, ^"Box/Single/Info/ShieldText").text, (panel.get_node(^"Box/Single/Info/Health") as ProgressBar).value]
	assert_array(after).is_equal(before)
	assert_that(name_label.get_theme_color(&"font_color")).is_equal(Color.RED)


## The panel does no work per frame and allocates no objects to show a shown unit's combat events.
func test_no_per_frame_work_or_allocation() -> void:
	var a := _unit(SWORDSMAN, 100000, 0, UnitStances.Stance.HOLD)
	var b := _unit(ARCHER)
	var panel := _panel(_context())
	_select([a, b])
	await get_tree().process_frame
	assert_bool(panel.is_processing()).is_false()
	assert_bool(panel.is_physics_processing()).is_false()
	a.health.apply_damage(1)
	var event := GameEvent.create(GameEvents.ORDER_ISSUED, a.entity_id, b.entity_id, null,
		{"command": Command.ATTACK, "recipients": [a.entity_id]})
	orders.emit(event)
	for i in 60:
		await get_tree().process_frame
	var objects := Performance.get_monitor(Performance.OBJECT_COUNT)
	var nodes := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var resources := Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	# 200 hits on a shown unit (each a DAMAGE_APPLIED the panel answers) and orders re-issued: the same cards
	# are redrawn. GameEvent.create is the damage's own allocation; it is freed before the next one.
	for i in 200:
		a.health.apply_damage(1)
		orders.emit(event)
	assert_float(Performance.get_monitor(Performance.OBJECT_COUNT)).is_less_equal(objects)
	assert_float(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)).is_equal(nodes)
	assert_float(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)).is_less_equal(resources)
	assert_str(panel.get_card(0).tooltip_text).is_equal("Swordsman: 99799 / 100000")


## Review of #540: a unit still selected after a selection change is read again (a repair has no event).
func test_a_selection_change_reads_the_units_it_keeps_again() -> void:
	var a := _unit(SWORDSMAN)
	var b := _unit(ARCHER)
	var model := _model()
	_select([a, b])
	a.health.apply_damage(10)
	a.health.is_repairable = true
	a.health.repair(10)
	assert_str(model.get_health_text(model.card_of(a.entity_id))).is_equal("30 / 40")
	_select([a])
	assert_str(model.get_health_text(0)).is_equal("40 / 40")


## Review of #540: the simulation cancels the running order after the replacement's ORDER_ISSUED; the
## replacement stays shown until its own end.
func test_the_end_of_a_replaced_order_keeps_the_replacement() -> void:
	var a := _unit(SWORDSMAN)
	var enemy := _unit(ARCHER, 20, 0, -1, TEAM + 1)
	var model := _model()
	_select([a])
	_issue(Command.MOVE, [a])
	orders.emit(GameEvent.create(GameEvents.ORDER_STARTED, a.entity_id, EntityId.INVALID, null, {"order_id": 1, "sequence": 0}))
	_issue(Command.ATTACK, [a], enemy.entity_id)
	orders.emit(GameEvent.create(GameEvents.ORDER_CANCELLED, a.entity_id, EntityId.INVALID, null, {"order_id": 1, "sequence": 0, "reason": "replaced"}))
	assert_str(model.get_order_text(0)).is_equal("attack")
	assert_int(model.get_target(0)).is_equal(enemy.entity_id)
	orders.emit(GameEvent.create(GameEvents.ORDER_STARTED, a.entity_id, EntityId.INVALID, null, {"order_id": 2, "sequence": 1}))
	assert_str(model.get_order_text(0)).is_equal("attack")
	orders.emit(GameEvent.create(GameEvents.ORDER_COMPLETED, a.entity_id, EntityId.INVALID, null, {"order_id": 2, "sequence": 1}))
	assert_str(model.get_order_text(0)).is_empty()


## Review of #540: an unselected target whose node leaves the tree is nobody's target, and the shown card redraws.
func test_an_unselected_target_that_leaves_the_tree_redraws_the_card() -> void:
	var a := _unit(SWORDSMAN)
	var b := _unit(ARCHER, 20, 0, -1, TEAM + 1)
	var c := _unit(ARCHER, 20, 0, -1, TEAM + 1)
	var panel := _panel(_context())
	_select([a])
	_issue(Command.ATTACK, [a], b.entity_id)
	var target_label := _label(panel, ^"Box/Single/Info/Target")
	assert_str(target_label.text).is_equal("target: Archer")
	assert_int(b.tree_exiting.get_connections().size()).is_equal(1)
	# Retargeting stops watching the old target.
	_issue(Command.ATTACK, [a], c.entity_id)
	assert_int(b.tree_exiting.get_connections().size()).is_equal(0)
	c.free()
	assert_bool(target_label.visible).is_false()
	assert_int(panel.model.get_target(0)).is_equal(EntityId.INVALID)
	assert_str(panel.model.get_order_text(0)).is_equal("attack")
	# release() drops every target watcher.
	_issue(Command.ATTACK, [a], b.entity_id)
	assert_int(b.tree_exiting.get_connections().size()).is_equal(1)
	panel.model.release()
	assert_int(b.tree_exiting.get_connections().size()).is_equal(0)


## Review of #540: a stance change redraws the stance, and passive drops the target the unit picked.
func test_a_stance_change_redraws_the_card() -> void:
	var a := _unit(SWORDSMAN, 40, 0, UnitStances.Stance.AGGRESSIVE)
	var enemy := _unit(ARCHER, 20, 0, -1, TEAM + 1)
	var feed := TargetAcquisitionFeed.new()
	a.attack.acquisition = feed
	var panel := _panel(_context())
	_select([a])
	a.attack.follow_acquisition(UnitStances.Action.IDLE, enemy, Vector2.ZERO)
	assert_str(_label(panel, ^"Box/Single/Info/Target").text).is_equal("target: Archer")
	a.attack.stance = UnitStances.Stance.PASSIVE
	assert_str(_label(panel, ^"Box/Single/Info/Stance").text).is_equal("stance: passive")
	assert_bool(_label(panel, ^"Box/Single/Info/Target").visible).is_false()
	assert_int(a.attack.stance_changed.get_connections().size()).is_equal(1)
	panel.model.release()
	assert_int(a.attack.stance_changed.get_connections().size()).is_equal(0)


## Review of #540: the single-unit view takes card clicks (Shift-click removes the last unit), and get_card()
## returns no hidden grid card.
func test_the_single_view_takes_clicks_and_has_no_grid_card() -> void:
	var a := _unit(SWORDSMAN)
	var b := _unit(ARCHER)
	var panel := _panel(_context())
	_select([a, b])
	assert_object(panel.get_card(0)).is_not_null()
	_select([b])
	assert_object(panel.get_card(0)).is_null()
	var single := panel.get_node(^"Box/Single") as Control
	assert_int(single.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	_click(single, true)
	assert_array(selection.get_selected_ids()).is_empty()
	assert_bool(panel.visible).is_false()
