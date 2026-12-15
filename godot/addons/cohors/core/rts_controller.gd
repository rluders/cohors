@tool
@icon("res://addons/cohors/core/rts_controller_icon.svg")
extends Node
class_name RTSController
## A player's controller: owns the team and points at its selection and command managers. It reacts
## to selection (E-02) and order (E-03) events from channels, never to manager signals, and keeps no
## global state (M1-11).

@export var team: int = 0:
	set(value):
		if value < 0:
			push_error("Team ID cannot be negative. Received: %d" % value)
			return
		team = value

@export var selection_manager: SelectionManager:
	set(value):
		selection_manager = value
		update_configuration_warnings()

@export var command_manager: CommandManager:
	set(value):
		command_manager = value
		update_configuration_warnings()

## Selection events to follow (usually the SelectionManager's channel).
@export var selection_events: EventChannel
## Order events to follow (usually the CommandManager's channel).
@export var order_events: EventChannel

## The current selection, from the last SELECTION_CHANGED.
var selected_ids: Array[int] = []
## The last ORDER_ISSUED or ORDER_FAILED event, or null.
var last_order: GameEvent


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if not selection_manager:
		warnings.append("The node 'SelectionManager' is missing. Add it to the scene and link it to the RTSController.")
	if not command_manager:
		warnings.append("The node 'CommandManager' is missing. Add it to the scene and link it to the RTSController.")
	return warnings


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	if selection_events != null:
		selection_events.subscribe(_on_selection_event)
	if order_events != null:
		order_events.subscribe(_on_order_event)


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	if selection_events != null:
		selection_events.unsubscribe(_on_selection_event)
	if order_events != null:
		order_events.unsubscribe(_on_order_event)


func _on_selection_event(event: GameEvent) -> void:
	if event.name == GameEvents.SELECTION_CHANGED:
		selected_ids.assign(event.payload["selected"])


func _on_order_event(event: GameEvent) -> void:
	if event.name == GameEvents.ORDER_ISSUED or event.name == GameEvents.ORDER_FAILED:
		last_order = event
