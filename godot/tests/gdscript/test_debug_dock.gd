extends GdUnitTestSuite
## M7-02: the debug dock and its model load headless, show data or an explicit "no data" message per
## panel, toggle overlays, stay read-only, refresh at a bounded rate, and stay out of exports.

const DOCK := "res://addons/cohors/editor/debug_dock.gd"
const GRAPH := "res://addons/cohors/editor/debug_graph.gd"
const PLUGIN := "res://addons/cohors/plugin.gd"
const PRESETS := "res://export_presets.cfg"
const RUNTIME := "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"
const BACKEND := "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"

var _root: Node


class FakeDriver extends Node:
	var tick := 0
	var units := 0
	var calls: Array[String] = []

	func get_tick() -> int:
		calls.append("get_tick")
		return tick

	func get_unit_count() -> int:
		return units

	func get_stage_milliseconds() -> PackedFloat64Array:
		return PackedFloat64Array([0.1, 0.2, 0.3, 0.4, 0.5])

	func get_total_dropped_steps() -> int:
		return 0

	func get_rejected_commands() -> int:
		return 0


class FakeVision extends Node:
	func get_debug_stats() -> Dictionary:
		return {"drawn_cells": 12}


func after_test() -> void:
	if is_instance_valid(_root):
		_root.free()


func _dock(root: Node) -> DebugDock:
	var dock: DebugDock = auto_free(load(DOCK).new())
	dock.root_provider = func() -> Node: return root
	add_child(dock)
	return dock


func test_scripts_load() -> void:
	for path in [DOCK, GRAPH, PLUGIN, "res://addons/cohors/debug/debug_dock_model.gd"]:
		var script: Script = load(path)
		assert_object(script).is_not_null()
		assert_bool(script.can_instantiate()).is_true()


func test_dock_opens_and_closes() -> void:
	var dock := _dock(null)
	dock.refresh()
	assert_int(dock.get_child_count()).is_greater(DebugDockModel.PANEL_ORDER.size())
	dock.get_parent().remove_child(dock)
	dock.queue_free()


func test_every_panel_says_no_data_without_a_backend() -> void:
	_root = Node.new()
	var dock := _dock(_root)
	dock.refresh()
	for id in DebugDockModel.PANEL_ORDER:
		assert_str(dock.panel_text(id)).starts_with("No data")
	assert_bool(dock.overlay_toggle.disabled).is_true()


func test_panels_show_live_data() -> void:
	_root = Node.new()
	var driver := FakeDriver.new()
	driver.units = 100
	driver.tick = 3
	_root.add_child(driver)
	var dock := _dock(_root)
	dock.refresh()
	assert_str(dock.panel_text("ticks")).contains("Stage steering (ms): 0.300")
	assert_str(dock.panel_text("snapshot")).contains("2400")
	assert_str(dock.panel_text("entities")).contains("Simulated units: 100")
	assert_str(dock.panel_text("grid")).starts_with("No data")


func test_vision_panel_reads_a_reporting_node() -> void:
	_root = Node.new()
	var vision := Node.new()
	vision.add_to_group(DebugDockModel.VISION_GROUP)
	_root.add_child(vision)
	# A group member without get_debug_stats() is ignored: the panel stays on "no data".
	var panel: Dictionary = DebugDockModel.new().collect(DebugDockModel.discover(_root))["vision"]
	assert_bool(panel["has_data"]).is_false()
	var reporting := FakeVision.new()
	reporting.add_to_group(DebugDockModel.VISION_GROUP)
	_root.add_child(reporting)
	var sources := DebugDockModel.discover(_root)
	assert_object(sources["vision"]).is_same(reporting)
	panel = DebugDockModel.new().collect(sources)["vision"]
	assert_bool(panel["has_data"]).is_true()
	assert_array(panel["rows"]).is_equal([["Drawn Cells", 12]])


# #476: in the editor discover() lists placeholder nodes (scripts that are not tool scripts) under
# "editor_only" instead of returning them; tools/ci/check-editor-scenes.sh covers the editor itself.
func test_placeholder_sources_say_they_run_only_in_the_game() -> void:
	_root = Node.new()
	var facade := SimulationFacade.new()
	_root.add_child(facade)
	var registry := EntityRegistry.new()
	_root.add_child(registry)
	var sources := {"facade": null, "driver": null, "runtime": null, "backend": null, "movement": null,
		"registry": null, "vision": null, "nav_overlays": [], "vision_overlays": [],
		"editor_only": {"driver": facade, "registry": registry}}
	var panels := DebugDockModel.new().collect(sources)
	for id in ["ticks", "snapshot", "movement"]:
		assert_str(panels[id]["message"]).is_equal("No data: SimulationFacade runs only in the game.")
	assert_str(panels["entities"]["message"]).is_equal("No data: EntityRegistry runs only in the game.")
	assert_str(panels["grid"]["message"]).is_equal("No data: no NavigationGridRuntime in the scene.")
	assert_int(DebugDockModel.unit_count(sources)).is_equal(0)


# Outside the editor every node is live; the editor side (placeholders set to null) runs in
# tools/ci/check-editor-scenes.sh, because Engine.is_editor_hint() is false here.
func test_a_running_game_reads_every_source() -> void:
	_root = Node.new()
	var facade := SimulationFacade.new()
	var runtime: Node = auto_free(load(RUNTIME).new())
	var backend: Node = auto_free(load(BACKEND).new())
	var movement := MovementSystem.new()
	var registry := EntityRegistry.new()
	var vision := FakeVision.new()
	vision.add_to_group(DebugDockModel.VISION_GROUP)
	for node: Node in [facade, runtime, backend, movement, registry, vision]:
		_root.add_child(node)
		assert_bool(DebugDockModel.is_live(node)).is_true()
	var sources := DebugDockModel.discover(_root)
	assert_dict(sources["editor_only"]).is_empty()
	assert_object(sources["facade"]).is_same(facade)
	assert_object(sources["driver"]).is_same(facade.driver)
	assert_object(sources["runtime"]).is_same(runtime)
	assert_object(sources["backend"]).is_same(backend)
	assert_object(sources["movement"]).is_same(movement)
	assert_object(sources["registry"]).is_same(registry)
	assert_object(sources["vision"]).is_same(vision)


func test_overlay_toggle_flips_overlays() -> void:
	_root = Node2D.new()
	var overlay := NavigationGridOverlay2D.new()
	overlay.enabled_in_editor = false
	overlay.enabled_at_runtime = false
	_root.add_child(overlay)
	var dock := _dock(_root)
	dock.refresh()
	assert_bool(dock.overlay_toggle.disabled).is_false()
	dock.overlay_toggle.button_pressed = true
	assert_bool(overlay.is_active()).is_true()
	dock.overlay_toggle.button_pressed = false
	assert_bool(overlay.is_active()).is_false()


func test_dock_only_reads_the_driver() -> void:
	_root = Node.new()
	var driver := FakeDriver.new()
	driver.units = 5
	driver.tick = 1
	_root.add_child(driver)
	var dock := _dock(_root)
	dock.refresh()
	dock.refresh()
	assert_int(driver.tick).is_equal(1)
	assert_int(driver.units).is_equal(5)
	assert_int(driver.get_child_count()).is_equal(0)


func test_rolling_percentiles_and_budget() -> void:
	var model := DebugDockModel.new()
	assert_bool(model.stats("frame", 100)["has_data"]).is_false()
	for i in 100:
		model.record(float(i + 1))
	var stats := model.stats("frame", 100)
	assert_float(stats["p50"]).is_equal(50.0)
	assert_float(stats["p95"]).is_equal(95.0)
	assert_float(stats["budget"]).is_equal(16.6)
	assert_bool(stats["within_budget"]).is_false()
	assert_float(DebugDockModel.budget_for(5000)["tick_ms"]).is_equal(33.3)


func test_ring_is_bounded() -> void:
	var model := DebugDockModel.new()
	for i in 1000:
		model.record(float(i))
	assert_int(model.frame_ms.size()).is_equal(model.frame_ms.capacity)
	assert_float(model.frame_ms.last()).is_equal(999.0)
	assert_float(model.frame_ms.ordered()[0]).is_equal(1000.0 - model.frame_ms.capacity)


func test_tick_sample_only_when_the_tick_advances() -> void:
	var model := DebugDockModel.new()
	model.record(1.0, 5, 2.0)
	model.record(1.0, 5, 2.0)
	model.record(1.0, 6, 3.0)
	assert_int(model.tick_ms.size()).is_equal(1)
	assert_float(model.tick_ms.last()).is_equal(3.0)


func test_panels_refresh_at_a_bounded_rate() -> void:
	_root = Node.new()
	var dock := _dock(_root)
	dock.refresh_interval = 0.25
	var before := dock.refresh_count
	for i in 20:
		dock._process(0.01)
	assert_int(dock.refresh_count - before).is_less_equal(1)
	assert_int(dock.model.frame_ms.size()).is_equal(20)
	assert_int(dock.graph.redraw_count).is_less_equal(2)


func test_exports_exclude_the_editor_folder() -> void:
	var config := ConfigFile.new()
	assert_int(config.load(PRESETS)).is_equal(OK)
	var checked := 0
	for section in config.get_sections():
		if section.begins_with("preset.") and not section.ends_with(".options"):
			assert_str(config.get_value(section, "exclude_filter")).contains("addons/cohors/editor/*")
			checked += 1
	assert_int(checked).is_greater(0)
