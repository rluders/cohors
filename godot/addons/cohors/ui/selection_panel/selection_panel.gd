@icon("res://addons/cohors/icons/selection_manager.svg")
class_name SelectionPanel
extends PanelContainer
## The HUD selection panel (#413). One unit selected: its name and icon (from its CatalogEntry when there is
## one), health and shield bars, and its stance, order and current target. Several selected: a grid of small
## cards grouped by kind, one card per kind with a count when more than `max_cards` are selected. Click a card
## to select only that unit, Shift-click to remove it, Ctrl-click to select only its kind. Instance
## selection_panel.tscn below a HudContext (or point `context_path` at one); it needs the context's
## `selection` and `combat_channel`, and reads orders from `orders_channel` when there is one.
##
## A SelectionPanelModel holds the state and turns the context's signals and events into it; this node only
## draws it, when the model says so, and does nothing per frame (no _process). Each card is an instance of
## `card_scene` with an `Icon` (TextureRect), a `Name` and a `Count` (Label) and a `Health` (ProgressBar) under
## `Box`. The look is the theme's: the cards use the `HudCard` type variation, the bars `HudHealthBar` and
## `HudShieldBar`. The panel and its cards stop the mouse, so a click on them never reaches the world; a card
## press, or a press on the single-unit view (as card 0), changes the selection through `SelectionManager.select_ids`
## only. The panel hides while nothing is
## selected.

const CARD_SCENE := "res://addons/cohors/ui/selection_panel/selection_card.tscn"

## The HudContext to read; empty uses the nearest ancestor HudContext.
@export var context_path: NodePath
## How many cards the grid holds; more selected units collapse into one card per kind.
@export_range(1, 100, 1) var max_cards := 12
## Cards per row.
@export_range(1, 20, 1) var columns := 6:
	set(value):
		columns = value
		var grid := get_node_or_null(^"Box/Grid") as GridContainer
		if grid != null:
			grid.columns = value
## The scene of one card (see above).
@export var card_scene: PackedScene

var model := SelectionPanelModel.new()
var context: HudContext

var _cards: Array[Control] = []
var _bind_pending := false


func _ready() -> void:
	if card_scene == null:
		card_scene = load(CARD_SCENE)
	columns = columns
	# The single-unit view takes the same clicks as a card (Shift-click removes the last unit).
	var single := get_node_or_null(^"Box/Single") as Control
	if single != null:
		single.mouse_filter = Control.MOUSE_FILTER_STOP
		single.gui_input.connect(_on_card_input.bind(0))
	model.layout_changed.connect(_draw_layout)
	model.card_changed.connect(_draw_card)
	_attach()


func _enter_tree() -> void:
	if is_node_ready():  # back in the tree after a move: find the context again
		_attach()


func _exit_tree() -> void:
	if context != null and context.bound.is_connected(rebind):
		context.bound.disconnect(rebind)
	context = null
	_bind_pending = false
	model.release()


func _attach() -> void:
	context = HudContext.find_for(self, context_path)
	if context != null:
		context.bound.connect(rebind)
	# Bind now when the context already has what the panel reads; otherwise at the end of the frame, so a game
	# that calls HudContext.bind() in its own _ready (after this one) gets no warning.
	if context != null and context.has_module(&"selection") and context.has_module(&"combat_channel"):
		rebind()
	else:
		_draw_layout()
		_bind_pending = true
		_bind_later.call_deferred()


## Reads the context again (after HudContext.bind()); `bound` calls it.
func rebind() -> void:
	_bind_pending = false
	model.bind(context, max_cards)


## The grid card drawn at `index`, or null when the grid does not show it (the single-unit view has no grid card).
## Tests and games restyle cards through it.
func get_card(index: int) -> Control:
	var grid_shown := model.get_layout() == SelectionPanelModel.Layout.MULTI or model.get_layout() == SelectionPanelModel.Layout.GROUPED
	return _cards[index] if grid_shown and index >= 0 and index < model.card_count() and index < _cards.size() else null


func _bind_later() -> void:
	if _bind_pending and is_inside_tree():
		rebind()


func _draw_layout() -> void:
	var layout := model.get_layout()
	visible = layout != SelectionPanelModel.Layout.EMPTY
	var single := get_node_or_null(^"Box/Single") as Control
	var grid := get_node_or_null(^"Box/Grid") as Control
	var more := get_node_or_null(^"Box/More") as Label
	if single == null or grid == null or more == null:
		push_warning("%s: no Box/Single, Box/Grid or Box/More node; instance selection_panel.tscn rather than the script alone." % name)
		return
	single.visible = layout == SelectionPanelModel.Layout.SINGLE
	grid.visible = layout == SelectionPanelModel.Layout.MULTI or layout == SelectionPanelModel.Layout.GROUPED
	var shown := model.card_count() if grid.visible else 0
	while _cards.size() < shown:
		var card: Control = card_scene.instantiate()
		card.mouse_filter = Control.MOUSE_FILTER_STOP
		card.gui_input.connect(_on_card_input.bind(_cards.size()))
		grid.add_child(card)
		_cards.append(card)
	for i in _cards.size():
		_cards[i].visible = i < shown
	more.visible = model.get_hidden_count() > 0
	more.text = "+%d" % model.get_hidden_count()
	for i in model.card_count():
		_draw_card(i)


func _draw_card(index: int) -> void:
	if model.get_layout() == SelectionPanelModel.Layout.SINGLE:
		_draw_single()
		return
	if index >= _cards.size() or index >= model.card_count():
		return
	var card := _cards[index]
	var icon := model.get_card_icon(index)
	var icon_rect := card.get_node(^"Box/Icon") as TextureRect
	icon_rect.texture = icon
	icon_rect.visible = icon != null
	var name_label := card.get_node(^"Box/Name") as Label
	name_label.text = model.get_card_name(index).left(3)
	name_label.visible = icon == null
	var count := model.get_card_count(index)
	var count_label := card.get_node(^"Box/Count") as Label
	count_label.text = "x%d" % count
	count_label.visible = model.get_layout() == SelectionPanelModel.Layout.GROUPED
	var health := card.get_node(^"Box/Health") as ProgressBar
	health.visible = model.has_health(index)
	health.value = _fraction(model.get_health(index), model.get_max_health(index))
	var tip := model.get_card_name(index) if count == 1 else "%d %s" % [count, model.get_card_name(index)]
	var health_text := model.get_health_text(index)
	card.tooltip_text = tip if health_text.is_empty() else "%s: %s" % [tip, health_text]


func _draw_single() -> void:
	var single := get_node_or_null(^"Box/Single")
	if single == null or model.card_count() == 0:
		return
	var icon := model.get_card_icon(0)
	var icon_rect := single.get_node(^"Icon") as TextureRect
	icon_rect.texture = icon
	icon_rect.visible = icon != null
	(single.get_node(^"Info/Name") as Label).text = model.get_card_name(0)
	var has_health := model.has_health(0)
	var health := single.get_node(^"Info/Health") as ProgressBar
	health.visible = has_health
	health.value = _fraction(model.get_health(0), model.get_max_health(0))
	_set_text(single.get_node(^"Info/HealthText") as Label, model.get_health_text(0))
	var shield := single.get_node(^"Info/Shield") as ProgressBar
	shield.visible = model.has_shield(0)
	shield.value = _fraction(model.get_shield(0), model.get_max_shield(0))
	_set_text(single.get_node(^"Info/ShieldText") as Label, model.get_shield_text(0))
	_set_text(single.get_node(^"Info/Stance") as Label, model.get_stance_text(0), "stance: ")
	_set_text(single.get_node(^"Info/Order") as Label, model.get_order_text(0), "order: ")
	_set_text(single.get_node(^"Info/Target") as Label, model.get_target_text(0), "target: ")


func _set_text(label: Label, text: String, prefix := "") -> void:
	label.visible = not text.is_empty()
	label.text = prefix + text


func _fraction(value: int, maximum: int) -> float:
	return clampf(float(value) / maximum, 0.0, 1.0) if maximum > 0 else 0.0


func _on_card_input(event: InputEvent, index: int) -> void:
	var press := event as InputEventMouseButton
	if press == null or not press.pressed or press.button_index != MOUSE_BUTTON_LEFT:
		return
	accept_event()
	model.press_card(index, press.shift_pressed, press.ctrl_pressed or press.meta_pressed)
