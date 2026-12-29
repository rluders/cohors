@icon("res://addons/cohors/icons/command_card.svg")
class_name CommandCard
extends PanelContainer
## The HUD command card (#415): a fixed grid of the selection's order, ability and production buttons, with
## hotkeys, the cooldown sweep, the charges, and the reason a button is disabled in its tooltip. Instance
## command_card.tscn below a HudContext (or point `context_path` at one) and set `catalog`.
##
## A CommandCardModel holds the state (what is shown, the rules for mixed selections, cells, hotkeys and
## disabled reasons are documented there); this node only draws it. It keeps `columns` x `rows` cells, each
## an instance of `cell_scene`, and redraws the one cell whose button changed when the model says so. It
## does nothing per frame (no _process). A click on a button presses it; a key press nobody handled first
## (_shortcut_input) presses the button with that hotkey, unless Ctrl, Alt or Meta is held. The card stops
## the mouse, so a click on it never reaches the world.
##
## The look is the theme's: buttons use the type variation `HudCommandButton`, the cooldown sweep
## `HudCooldownBar` (a ProgressBar that empties from the top as the ability recovers) and the hotkey and
## charge texts `HudHotkeyLabel`. A cell without a button keeps its place with its button hidden.

const CELL_SCENE := "res://addons/cohors/ui/command_card/command_card_cell.tscn"

## The HudContext to read; empty uses the nearest ancestor HudContext.
@export var context_path: NodePath
## Where production items and ability names, icons, hotkeys and cells come from; null uses the context's `catalog`.
@export var catalog: Catalog
## The order buttons; empty uses CommandCardOrder.defaults() (Move, Stop, Hold, Attack-move).
@export var orders: Array[CommandCardOrder] = []
@export_range(1, 8, 1) var columns := CommandCardModel.DEFAULT_COLUMNS
@export_range(1, 8, 1) var rows := CommandCardModel.DEFAULT_ROWS
## The scene of one cell: a Control with a `Button` holding `Cooldown` (ProgressBar), `Hotkey` and
## `Charges` (Labels).
@export var cell_scene: PackedScene

var model := CommandCardModel.new()
var context: HudContext

var _cells: Array[Control] = []
var _drawn: Array[CommandCardButton] = [] # the button each cell shows, or null
var _bind_pending := false


func _ready() -> void:
	if cell_scene == null:
		cell_scene = load(CELL_SCENE)
	model.buttons_changed.connect(_draw_all)
	model.button_changed.connect(_draw_button)
	_make_cells()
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


func _shortcut_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return
	var index := model.index_of_hotkey(key.keycode)
	if index < 0:
		return
	model.press(index)
	get_viewport().set_input_as_handled()


## Reads the context again (after HudContext.bind()); `bound` calls it.
func rebind() -> void:
	_bind_pending = false
	var grid := get_node_or_null(^"Grid") as GridContainer
	if columns * rows != _cells.size() or (grid != null and grid.columns != columns):
		_make_cells()  # the shape changed (5 x 3 to 3 x 5 has as many cells): the grid follows it
	model.bind(context, catalog, orders, columns, rows)


## The cell at (column, row), or null outside the grid (tests and games restyle cells through it).
func get_cell(cell: Vector2i) -> Control:
	if cell.x < 0 or cell.y < 0 or cell.x >= columns or cell.y >= rows:
		return null
	return _cells[cell.y * columns + cell.x]


## The Button of the cell at (column, row), or null.
func get_cell_button(cell: Vector2i) -> Button:
	var node := get_cell(cell)
	return node.get_node(^"Button") as Button if node != null else null


func _attach() -> void:
	context = HudContext.find_for(self, context_path)
	if context != null:
		context.bound.connect(rebind)
	# As the resource bar: bind now when the context has what the card reads, else at the end of the frame.
	if context != null and context.has_module(&"selection_channel"):
		rebind()
	else:
		_draw_all()
		_bind_pending = true
		_bind_later.call_deferred()


func _bind_later() -> void:
	if _bind_pending and is_inside_tree():
		rebind()


func _make_cells() -> void:
	var grid := get_node_or_null(^"Grid") as GridContainer
	if grid == null:
		push_warning("%s: no Grid node; instance command_card.tscn rather than the script alone." % name)
		return
	for cell in _cells:
		grid.remove_child(cell)  # out of the layout now; freed at the end of the frame
		cell.queue_free()
	_cells.clear()
	_drawn.clear()
	grid.columns = columns
	for i in columns * rows:
		var cell: Control = cell_scene.instantiate()
		grid.add_child(cell)
		(cell.get_node(^"Button") as Button).pressed.connect(_on_cell_pressed.bind(i))
		_cells.append(cell)
		_drawn.append(null)


func _draw_all() -> void:
	for i in _drawn.size():
		_drawn[i] = null
	for i in model.button_count():
		var button := model.get_button(i)
		var index := button.cell.y * columns + button.cell.x
		if index >= 0 and index < _drawn.size():
			_drawn[index] = button
	for i in _cells.size():
		_draw_cell(i)


func _draw_button(index: int) -> void:
	var button := model.get_button(index)
	var cell := button.cell.y * columns + button.cell.x
	if cell >= 0 and cell < _cells.size() and _drawn[cell] == button:
		_draw_cell(cell)


func _draw_cell(index: int) -> void:
	var data := _drawn[index]
	var button := _cells[index].get_node(^"Button") as Button
	button.visible = data != null
	if data == null:
		return
	button.text = data.label
	button.icon = data.icon
	button.disabled = not data.enabled
	button.tooltip_text = data.get_tooltip()
	(button.get_node(^"Hotkey") as Label).text = data.get_hotkey_text()
	var cooldown := button.get_node(^"Cooldown") as ProgressBar
	cooldown.visible = data.cooldown > 0.0
	cooldown.value = data.cooldown
	var charges := button.get_node(^"Charges") as Label
	charges.visible = data.charges >= 0
	charges.text = str(data.charges)


func _on_cell_pressed(index: int) -> void:
	var data := _drawn[index] if index < _drawn.size() else null
	if data != null:
		model.press(model.index_of_button(data))
