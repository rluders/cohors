extends Node
## Calls `on_physics` from _physics_process (M0.5-02). Two probes at the lowest and highest
## process_physics_priority bracket every other node's _physics_process in a physics step.

var on_physics: Callable


func _physics_process(_delta: float) -> void:
	if on_physics.is_valid():
		on_physics.call()
