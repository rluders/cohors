@icon("res://addons/cohors/icons/resource_bar.svg")
class_name ResourceBar
extends PanelContainer
## The HUD resource bar (#412): one item per resource type of the local team's stock (icon, amount and
## the optional capacity) and the population `used / capacity`, highlighted while population holds
## production (#343). Instance resource_bar.tscn below a HudContext (or point `context_path` at one).
##
## A ResourceBarModel holds the state and turns the context's signals and events into it; this node only
## draws it. It redraws the one item that changed when the model says so and does nothing per frame
## (no _process). Each item is an instance of `item_scene` with an `Icon` (TextureRect) and an `Amount`
## (Label); a highlighted amount uses the theme type variation `HudWarningLabel`, so the look stays in the
## theme. The bar stops the mouse, so a click on it never reaches the world.

## The type variation a highlighted amount (population blocked) uses; the theme defines its look.
const WARNING_VARIATION := &"HudWarningLabel"
const ITEM_SCENE := "res://addons/cohors/ui/resource_bar/resource_bar_item.tscn"

## The HudContext to read; empty uses the nearest ancestor HudContext.
@export var context_path: NodePath
## Resource types shown first, in order, even at 0; any other type the stock changes joins after them.
@export var resource_types: PackedStringArray = []
## The icon of each resource type; a type without one shows its name instead.
@export var icons: Dictionary[String, Texture2D] = {}
## The icon of the population item; without one it shows "pop".
@export var population_icon: Texture2D
@export var show_population := true
## The scene of one item: an `Icon` TextureRect and an `Amount` Label.
@export var item_scene: PackedScene

var model := ResourceBarModel.new()
var context: HudContext

var _items: Array[Control] = []
var _population_item: Control
var _bind_pending := false


func _ready() -> void:
	if item_scene == null:
		item_scene = load(ITEM_SCENE)
	_population_item = get_node_or_null(^"Row/Population")
	model.items_changed.connect(_draw_items)
	model.item_changed.connect(_draw_item)
	model.population_updated.connect(_draw_population)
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
	# Bind now when the context already has what the bar reads; otherwise at the end of the frame, so a
	# game that calls HudContext.bind() in its own _ready (after this one) gets no warning.
	if context != null and context.has_module(&"economy") and (not show_population or context.has_module(&"population")):
		rebind()
	else:
		_draw_population()
		_bind_pending = true
		_bind_later.call_deferred()


## Reads the context again (after HudContext.bind()); `bound` calls it.
func rebind() -> void:
	_bind_pending = false
	model.bind(context, resource_types, show_population)


## The item drawn for `type`, or null when it is not shown (tests and games restyle items through it).
func get_item(type: String) -> Control:
	var index := model.index_of(type)
	return _items[index] if index >= 0 and index < _items.size() else null


func get_population_item() -> Control:
	return _population_item


func _bind_later() -> void:
	if _bind_pending and is_inside_tree():
		rebind()


func _draw_items() -> void:
	var row := get_node_or_null(^"Row/Resources")
	if row == null:
		push_warning("%s: no Row/Resources node; instance resource_bar.tscn rather than the script alone." % name)
		return
	while _items.size() < model.item_count():
		var item: Control = item_scene.instantiate()
		row.add_child(item)
		_items.append(item)
	while _items.size() > model.item_count():
		_items.pop_back().queue_free()
	for i in _items.size():
		_draw_item(i)


func _draw_item(index: int) -> void:
	if index >= _items.size():
		return
	var item := _items[index]
	var type := model.get_type(index)
	var icon: Texture2D = icons.get(type)
	_set_item(item, icon, model.get_amount_text(index) if icon != null else "%s %s" % [type, model.get_amount_text(index)], false)
	item.tooltip_text = type


func _draw_population() -> void:
	if _population_item == null:
		return
	_population_item.visible = model.has_population()
	var text := model.get_population_text()
	_set_item(_population_item, population_icon, text if population_icon != null else "pop " + text, model.is_population_blocked())
	_population_item.tooltip_text = "population (production waits)" if model.is_population_blocked() else "population"


func _set_item(item: Control, icon: Texture2D, text: String, warning: bool) -> void:
	var icon_rect := item.get_node(^"Icon") as TextureRect
	icon_rect.texture = icon
	icon_rect.visible = icon != null
	var label := item.get_node(^"Amount") as Label
	label.text = text
	label.theme_type_variation = WARNING_VARIATION if warning else &""
