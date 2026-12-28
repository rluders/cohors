@icon("res://addons/cohors/icons/production.svg")
class_name ProductionQueue
extends PanelContainer
## The HUD production queue (#414): for one selected producer, its queued items (icon, or the name without
## one), a bar with the progress of the head item, a `population blocked` label while the head waits for
## population (#343), and the rally point with a button that sets it (#344). Click an item to cancel it. With
## no producer selected the panel hides. Instance production_queue.tscn below a HudContext (or point
## `context_path` at one).
##
## A ProductionQueueModel holds the state and follows the selection and the producer's signals; this node
## only draws it, when the model says so, and does nothing per frame (no _process): a progress step only sets
## the bar's value. Each item is an instance of `item_scene`: a Button with an `Icon` (TextureRect) and a
## `Name` (Label) that wraps over two lines and ends in an ellipsis when it is still too long, so a name
## without an icon stays inside its item. Items use the theme type variation `HudSlot`, the bar
## `HudProgressBar` and the blocked label `HudWarningLabel`, so the look stays in the theme. The panel and
## its buttons stop the mouse, so a click on them never reaches the world. The rally button is disabled while the context has no CommandManager.

const ITEM_SCENE := "res://addons/cohors/ui/production_queue/production_queue_item.tscn"

## The HudContext to read; empty uses the nearest ancestor HudContext.
@export var context_path: NodePath
## The scene of one item: a Button with an `Icon` TextureRect and a `Name` Label.
@export var item_scene: PackedScene

var model := ProductionQueueModel.new()
var context: HudContext

var _items: Array[Control] = []
var _bind_pending := false


func _ready() -> void:
	if item_scene == null:
		item_scene = load(ITEM_SCENE)
	model.producer_changed.connect(_draw_all)
	model.queue_changed.connect(_draw_queue)
	model.progress_changed.connect(_draw_progress)
	model.rally_changed.connect(_draw_rally)
	var rally_button := get_node_or_null(^"Column/Status/SetRally") as Button
	if rally_button != null:
		rally_button.pressed.connect(_on_set_rally_pressed)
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
		_draw_all()
		_bind_pending = true
		_bind_later.call_deferred()


## Reads the context again (after HudContext.bind()); `bound` calls it.
func rebind() -> void:
	_bind_pending = false
	model.bind(context)


## The item drawn at `index` (0 = in progress), or null when the queue has no such item.
func get_item(index: int) -> Control:
	return _items[index] if index >= 0 and index < model.get_item_count() and index < _items.size() else null


## The number of items drawn: the queue's length.
func get_item_count() -> int:
	return mini(_items.size(), model.get_item_count())


func _bind_later() -> void:
	if _bind_pending and is_inside_tree():
		rebind()


func _draw_all() -> void:
	visible = model.has_producer()
	_draw_queue()
	_draw_rally()


func _draw_queue() -> void:
	var row := get_node_or_null(^"Column/Items")
	if row == null:
		push_warning("%s: no Column/Items node; instance production_queue.tscn rather than the script alone." % name)
		return
	while _items.size() < model.get_item_count():
		var item: Control = item_scene.instantiate()
		row.add_child(item)
		(item as BaseButton).pressed.connect(_on_item_pressed.bind(_items.size()))
		_items.append(item)
	# Items past the queue's length are hidden, not freed: a queue that shrinks and grows again reuses them.
	for i in _items.size():
		_items[i].visible = i < model.get_item_count()
		if _items[i].visible:
			_draw_item(i)
	var blocked := get_node_or_null(^"Column/Status/Blocked") as Control
	if blocked != null:
		blocked.visible = model.is_blocked()
	_draw_progress()


func _draw_item(index: int) -> void:
	var item := _items[index]
	var icon := model.get_item_icon(index)
	var icon_rect := item.get_node(^"Icon") as TextureRect
	icon_rect.texture = icon
	icon_rect.visible = icon != null
	var label := item.get_node(^"Name") as Label
	label.text = model.get_item_name(index)
	label.visible = icon == null
	item.tooltip_text = model.get_item_tooltip(index)


func _draw_progress() -> void:
	var bar := get_node_or_null(^"Column/Progress") as Range
	if bar != null:
		bar.value = model.get_progress()


func _draw_rally() -> void:
	var label := get_node_or_null(^"Column/Status/Rally") as Label
	if label != null:
		label.text = model.get_rally_text()
	var button := get_node_or_null(^"Column/Status/SetRally") as Button
	if button != null:
		button.disabled = not model.can_set_rally()


func _on_item_pressed(index: int) -> void:
	model.cancel(index)


func _on_set_rally_pressed() -> void:
	model.begin_rally()
