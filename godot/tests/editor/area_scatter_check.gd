@tool
extends Node3D
## #440: AreaScatter3D layers that filter on navigation cells must place the same instances in the
## editor as in the game, from a saved NavigationGridResource and from a NavigationGridRuntime.
## tools/ci/check-area-scatter-editor.sh opens this scene in a headless editor and runs it as a game,
## and compares the "area_scatter_check" lines the two print. area_scatter_check_grid.tres is a
## 20 x 20 grid of one-metre cells from (-10, -10) with the cells at x < 0 blocked, as _grid() in
## tests/gdscript/test_area_scatter_3d.gd builds it.


func _ready() -> void:
	# In the editor only the headless check reports and quits: a developer who opens this scene must
	# not have the editor closed.
	if Engine.is_editor_hint() and (get_tree().edited_scene_root != self or DisplayServer.get_name() != "headless"):
		return
	# Let the queued regenerations run.
	await get_tree().process_frame
	await get_tree().process_frame
	print("area_scatter_check grid=%d runtime=%d" % [
		($FromGrid as AreaScatter3D).instance_count(), ($FromRuntime as AreaScatter3D).instance_count()])
	get_tree().quit()
