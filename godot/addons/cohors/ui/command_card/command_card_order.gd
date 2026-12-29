@tool
@icon("res://addons/cohors/icons/command_card.svg")
class_name CommandCardOrder
extends Resource
## One order button of a command card (#415): which order, how it is labelled, its cell and its hotkey.
## A CommandCard without `orders` uses defaults(): Move (M), Stop (S), Hold (H) and Attack-move (A) on the
## top row. The card shows an order only when every selected entity takes it (`HudContext.describe_entity`
## "orders"). MOVE and ATTACK_MOVE need a target: the button starts CommandManager.begin_targeting; STOP
## and HOLD act at once (CommandManager.issue_stop, issue_hold).

## The order: Command.MOVE, Command.STOP, Command.HOLD or Command.ATTACK_MOVE.
@export var order: StringName
@export var display_name := ""
@export var icon: Texture2D
## The key that presses it. KEY_NONE: no hotkey.
@export var hotkey: Key = KEY_NONE
## (column, row) from the top left; (-1, -1): the first free cell of the top row.
@export var cell := Vector2i(-1, -1)

## The orders a card can issue, and whether each needs a target.
const TARGETED: Array[StringName] = [Command.MOVE, Command.ATTACK_MOVE]
const INSTANT: Array[StringName] = [Command.STOP, Command.HOLD]


static func create(order_id: StringName, label: String, key: Key, at: Vector2i) -> CommandCardOrder:
	var definition := CommandCardOrder.new()
	definition.order = order_id
	definition.display_name = label
	definition.hotkey = key
	definition.cell = at
	return definition


## Move (M), Stop (S), Hold (H) and Attack-move (A), in the first four cells of the top row.
static func defaults() -> Array[CommandCardOrder]:
	return [
		create(Command.MOVE, "Move", KEY_M, Vector2i(0, 0)),
		create(Command.STOP, "Stop", KEY_S, Vector2i(1, 0)),
		create(Command.HOLD, "Hold", KEY_H, Vector2i(2, 0)),
		create(Command.ATTACK_MOVE, "Attack-move", KEY_A, Vector2i(3, 0)),
	] as Array[CommandCardOrder]


## True when the button starts targeting instead of acting at once.
func is_targeted() -> bool:
	return order in TARGETED
