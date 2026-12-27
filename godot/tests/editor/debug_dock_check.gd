@tool
extends Node
## #476: the debug dock must read only the nodes whose methods run. In the editor, a node whose script
## is not a tool script (SimulationFacade, the C# SimulationDriver and GridNavigationBackend) is a
## placeholder without methods; the dock shows "runs only in the game" for it instead of calling it.
## tools/ci/check-editor-scenes.sh opens this scene in a headless editor and runs it as a game, fails
## on any script error, and checks the "debug_dock_check" line each run prints per panel. The scene
## holds one source per panel; the grid (area_scatter_check_grid.tres) is 20 x 20 cells, and the vision
## overlay has no manager, so its panel says it has no stats yet.


func _ready() -> void:
	# In the editor only the headless check reports and quits: a developer who opens this scene must
	# not have the editor closed.
	if Engine.is_editor_hint() and (get_tree().edited_scene_root != self or DisplayServer.get_name() != "headless"):
		return
	await get_tree().process_frame
	var dock: DebugDock = load("res://addons/cohors/editor/debug_dock.gd").new()
	dock.root_provider = func() -> Node: return self
	add_child(dock)
	dock.refresh()
	dock._record(16.0)
	dock.refresh()
	for id in DebugDockModel.PANEL_ORDER:
		print("debug_dock_check %s: %s" % [id, dock.panel_text(id).replace("\n", " | ")])
	dock.queue_free()
	get_tree().quit()
