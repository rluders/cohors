extends State
## Demo move state: order bookkeeping only (M3-08). It snaps the ordered point onto the navigation map,
## hands it to the unit's movement API (UnitEntity.move), and goes back to idle when the order
## finishes or fails. It never writes position or velocity: the world's MovementSystem is the only
## movement owner, and the unit's MovementProfile is its only speed. Leaving the state (an idle order)
## ends the move with UnitEntity.stop().

var target_position: Vector3
var body: UnitEntity

func _ready() -> void:
	body = get_root_node()
	body.movement_finished.connect(_on_movement_ended)
	body.movement_failed.connect(_on_movement_ended.unbind(1))

# Data is of type MoveData
func enter(data: StateData = null) -> void:
	if data is not MoveData:
		push_error("Expected MoveData but received %s" % data.get_class() if data else "null")
		return

	target_position = data.target_position

	var navmap = body.get_world_3d().get_navigation_map()
	var closest_point = NavigationServer3D.map_get_closest_point(navmap, target_position)
	body.move(closest_point)

	print_debug("Entering %s State to position: " % self.name, closest_point)

func exit(data: StateData = null) -> void:
	# A new move order replaces the current one in enter(); any other state ends it here.
	if body.is_moving():
		body.stop()
	print_debug("Exiting %s State" % self.name)
	super(data)

func _on_movement_ended() -> void:
	if get_state_machine().current_state == self:
		state_transitioned.emit(self, "idle")
