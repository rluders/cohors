@tool
@icon("res://addons/cohors/icons/state_machine.svg")
extends Node
class_name StateMachine
## A node-local state machine over its child State nodes. It emits `state_changed` (E-08) on each transition.
## State names are the lowercased node names, matched case-insensitively.

signal state_changed(new_state_name: String)

@export var initial_state : State

var current_state : State
var states : Dictionary = {}

var _previous_state_name : String = ""

func _ready() -> void:
	if NodeWarnings.idle_in_editor(self):
		return
	for child in get_children():
		if child is State:
			states[child.get_state_name()] = child
			child.state_transitioned.connect(_on_state_transitioned)
	
	if initial_state:
		transition_to(initial_state.get_state_name())

## The scene tree warnings (#398): the state entered at ready must be one of the child States.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if initial_state == null:
		if _first_state() != null:
			warnings.append("initial_state is empty: no state runs until code calls transition_to(). Set initial_state to one of the child States.")
	elif initial_state.get_parent() != self:
		warnings.append("initial_state (%s) is not a child of this StateMachine: it is never found, and ready fails. Pick one of its child States." % initial_state.name)
	return warnings


## Quick fix (#398): start in the first child State.
func get_configuration_fixes() -> Array[Dictionary]:
	var fixes: Array[Dictionary] = []
	var first := _first_state()
	if initial_state == null and first != null:
		fixes.append({"label": "Set initial_state to %s" % first.name, "property": &"initial_state", "value": first})
	return fixes


func _first_state() -> State:
	for child in get_children():
		if child is State:
			return child
	return null


func _process(delta: float) -> void:
	if current_state:
		current_state.update(delta)

func _physics_process(delta: float) -> void:
	if current_state:
		current_state.physics_update(delta)

## Leaves the current state and enters `state_name` (matched like get_state()). `data` goes to the
## current state's exit() and then to the new state's enter(). An unknown name is an error and
## leaves the machine unchanged.
func transition_to(state_name: String, data: StateData = null) -> void:
	var new_state := get_state(state_name)

	if not new_state:
		push_error("State '%s' not found" % state_name)
		return
	
	if current_state:
		_previous_state_name = current_state.get_state_name()
		current_state.exit(data)

	current_state = new_state
	current_state.enter(data)

	state_changed.emit(new_state.get_state_name())

func _on_state_transitioned(state: State, new_state_name: String, data: StateData = null) -> void:
	if state != current_state:
		return
	
	transition_to(new_state_name, data)

## Returns the state stored under `state_name`, compared case-insensitively (the key is
## State.get_state_name()), or null.
func get_state(state_name: String) -> State:
	return states.get(state_name.to_lower())

## The name of the current state, or an empty string before the first transition.
func get_current_state_name() -> String:
	return current_state.get_state_name() if current_state else ""

## The name of the state the last transition left, or an empty string when none.
func get_previous_state_name() -> String:
	return _previous_state_name

func get_root_node():
	return get_parent()
