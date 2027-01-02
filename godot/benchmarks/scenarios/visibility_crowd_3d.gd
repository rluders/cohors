extends "res://benchmarks/scenarios/common/visibility_scenario.gd"
## Visibility sweep on the Node/MovementSystem 3D crowd path (all units keep ticking; only the camera
## view changes). --variant selects the visible fraction: all, 75, 50, or 25.
##
## godot --path godot --resolution 1280x720 --windowed \
##     --script res://benchmarks/benchmark_runner.gd -- \
##     --scenario visibility_crowd_3d --variant 50 --units 10000 --steering native \
##     --seed 1 --warmup 120 --frames 300 --warmup-ms 5000 --measure-ms 10000


func _init() -> void:
	set_path_kind("crowd")
