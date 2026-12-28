@icon("res://addons/cohors/icons/selection_manager.svg")
class_name ControlGroupBar
extends PanelContainer
## The HUD control group bar (#414): ten slots, one per control group of the context's SelectionManager, in
## keyboard order (1 to 9, then 0). Each shows its digit, its live member count and the icon of its kind
## (the kind's name, cut with an ellipsis to fit, when it has no icon). Click a slot to select its group, double-click to centre the
## camera on it, Ctrl+click to save the current selection as that group. Instance control_group_bar.tscn
## below a HudContext (or point `context_path` at one).
##
## A ControlGroupBarModel holds the state and follows `control_groups_changed`; this node only draws it. It
## redraws the one slot that changed when the model says so and does nothing per frame (no _process). Each
## slot is an instance of `slot_scene`: a Button with an `Icon` (TextureRect), a `Digit`, a `Count` and an
## optional `Kind` (Labels). A slot uses the theme type variation `HudSlot`, an empty one `HudSlotEmpty`, so the look stays in
## the theme. The bar and its slots stop the mouse, so a click on them never reaches the world.

const SLOT_VARIATION := &"HudSlot"
const EMPTY_VARIATION := &"HudSlotEmpty"
const SLOT_SCENE := "res://addons/cohors/ui/control_group_bar/control_group_slot.tscn"
## The digits in slot order: the keyboard's row.
const DIGITS: Array[int] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 0]

## The HudContext to read; empty uses the nearest ancestor HudContext.
@export var context_path: NodePath
## Hide the slots of empty groups (they still take Ctrl+click while shown).
@export var hide_empty := false
## The scene of one slot: a Button with an `Icon` TextureRect, `Digit` and `Count` Labels and an optional `Kind`
## Label (the kind's name, shown without an icon).
@export var slot_scene: PackedScene

var model := ControlGroupBarModel.new()
var context: HudContext

var _slots: Array[Control] = [] # by digit
var _bind_pending := false


func _ready() -> void:
	if slot_scene == null:
		slot_scene = load(SLOT_SCENE)
	_make_slots()
	model.slots_changed.connect(_draw_slots)
	model.slot_changed.connect(_draw_slot)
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
	# Bind now when the context already has the selection; otherwise at the end of the frame, so a game that
	# calls HudContext.bind() in its own _ready (after this one) gets no warning.
	if context != null and context.has_module(&"selection"):
		rebind()
	else:
		_draw_slots()
		_bind_pending = true
		_bind_later.call_deferred()


## Reads the context again (after HudContext.bind()); `bound` calls it.
func rebind() -> void:
	_bind_pending = false
	model.bind(context)


## The slot drawn for group `digit` (tests and games restyle slots through it), or null.
func get_slot(digit: int) -> Control:
	return _slots[digit] if digit >= 0 and digit < _slots.size() else null


func _bind_later() -> void:
	if _bind_pending and is_inside_tree():
		rebind()


func _make_slots() -> void:
	var row := get_node_or_null(^"Slots")
	if row == null:
		push_warning("%s: no Slots node; instance control_group_bar.tscn rather than the script alone." % name)
		return
	_slots.resize(ControlGroupBarModel.DIGIT_COUNT)
	for digit in DIGITS:
		var slot: Control = slot_scene.instantiate()
		row.add_child(slot)
		slot.gui_input.connect(_on_slot_input.bind(digit))
		(slot.get_node(^"Digit") as Label).text = str(digit)
		_slots[digit] = slot


func _on_slot_input(event: InputEvent, digit: int) -> void:
	var button := event as InputEventMouseButton
	if button == null or not button.pressed or button.button_index != MOUSE_BUTTON_LEFT:
		return
	model.press(digit, button.double_click, button.ctrl_pressed or button.meta_pressed)
	accept_event()


func _draw_slots() -> void:
	for digit in _slots.size():
		_draw_slot(digit)


func _draw_slot(digit: int) -> void:
	var slot := get_slot(digit)
	if slot == null:
		return
	var empty := model.is_empty(digit)
	var icon := model.get_icon(digit)
	var icon_rect := slot.get_node(^"Icon") as TextureRect
	icon_rect.texture = icon
	icon_rect.visible = icon != null
	(slot.get_node(^"Count") as Label).text = model.get_count_text(digit)
	# Without an icon the kind's name takes the icon's place, cut with an ellipsis when it is wider than the slot.
	var kind := slot.get_node_or_null(^"Kind") as Label
	if kind != null:
		kind.text = model.get_kind_name(digit)
		kind.visible = icon == null and not empty
	slot.tooltip_text = model.get_tooltip(digit)
	slot.theme_type_variation = EMPTY_VARIATION if empty else SLOT_VARIATION
	slot.visible = not (hide_empty and empty)
