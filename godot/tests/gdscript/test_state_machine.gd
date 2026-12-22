extends GdUnitTestSuite
## #21: StateMachine transition data, previous/current state names and name lookup.

## Records every enter/exit with the data it received.
class RecordingState extends State:
	var log: Array = []

	func enter(data: StateData = null) -> void:
		log.append(["enter", data])

	func exit(data: StateData = null) -> void:
		log.append(["exit", data])
		super(data)


var machine: StateMachine
var idle: RecordingState
var move: RecordingState


func before_test() -> void:
	machine = auto_free(StateMachine.new())
	idle = RecordingState.new()
	idle.name = "Idle"
	move = RecordingState.new()
	move.name = "Move"
	machine.add_child(idle)
	machine.add_child(move)
	machine.initial_state = idle
	add_child(machine)
	idle.log.clear()


func test_initial_state_has_no_previous_state() -> void:
	assert_str(machine.get_current_state_name()).is_equal("idle")
	assert_str(machine.get_previous_state_name()).is_equal("")


func test_names_are_empty_before_the_first_transition() -> void:
	var empty: StateMachine = auto_free(StateMachine.new())
	assert_str(empty.get_current_state_name()).is_equal("")
	assert_str(empty.get_previous_state_name()).is_equal("")


func test_transition_to_passes_data_to_exit_and_enter() -> void:
	var data := StateData.new()
	machine.transition_to("move", data)
	assert_array(idle.log).contains_exactly([["exit", data]])
	assert_array(move.log).contains_exactly([["enter", data]])
	assert_array(data.previous_states).contains_exactly(["idle"])


func test_signal_passes_data_to_exit_and_enter() -> void:
	var data := StateData.new()
	idle.state_transitioned.emit(idle, "move", data)
	assert_object(machine.current_state).is_same(move)
	assert_array(idle.log).contains_exactly([["exit", data]])
	assert_array(move.log).contains_exactly([["enter", data]])
	assert_array(data.previous_states).contains_exactly(["idle"])


func test_signal_without_data_still_transitions() -> void:
	idle.state_transitioned.emit(idle, "move")
	assert_object(machine.current_state).is_same(move)
	assert_array(move.log).contains_exactly([["enter", null]])


func test_signal_from_a_state_that_is_not_current_is_ignored() -> void:
	move.state_transitioned.emit(move, "move", StateData.new())
	assert_object(machine.current_state).is_same(idle)
	assert_array(move.log).is_empty()


func test_previous_and_current_names_follow_transitions() -> void:
	machine.transition_to("move")
	assert_str(machine.get_current_state_name()).is_equal("move")
	assert_str(machine.get_previous_state_name()).is_equal("idle")
	machine.transition_to("idle")
	assert_str(machine.get_current_state_name()).is_equal("idle")
	assert_str(machine.get_previous_state_name()).is_equal("move")


func test_state_names_match_case_insensitively() -> void:
	assert_object(machine.get_state("Move")).is_same(move)
	assert_object(machine.get_state("move")).is_same(move)
	var changed: Array[String] = []
	machine.state_changed.connect(func(state_name: String) -> void: changed.append(state_name))
	machine.transition_to("Move")
	assert_object(machine.current_state).is_same(move)
	assert_array(changed).contains_exactly(["move"])


func test_unknown_state_errors_and_keeps_the_machine_unchanged() -> void:
	machine.transition_to("move")
	assert_error(func() -> void: machine.transition_to("attack")).is_push_error("State 'attack' not found")
	assert_object(machine.current_state).is_same(move)
	assert_str(machine.get_current_state_name()).is_equal("move")
	assert_str(machine.get_previous_state_name()).is_equal("idle")
	assert_array(move.log).contains_exactly([["enter", null]])
