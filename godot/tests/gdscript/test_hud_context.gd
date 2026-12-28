extends GdUnitTestSuite
## #412: the HudContext every HUD widget reads. bind() sets modules in one call and reports what it skipped;
## a widget whose context lacks a module warns once, naming both, and does not fail; widgets find their
## context by path or as the nearest ancestor.


func _context() -> HudContext:
	return auto_free(HudContext.new())


func test_bind_sets_the_modules_and_emits_bound_once() -> void:
	var hud := _context()
	var economy := EconomyModule.new()
	var population := PopulationModule.new()
	var channel := EventChannel.new()
	var team_of := func(_id: int) -> int: return 2
	var emitted := [0]
	hud.bound.connect(func() -> void: emitted[0] += 1)
	assert_bool(hud.bind({"economy": economy, "population": population, "production_channel": channel,
		"local_team": 2, "team_of": team_of})).is_true()
	assert_int(emitted[0]).is_equal(1)
	assert_object(hud.economy).is_same(economy)
	assert_object(hud.population).is_same(population)
	assert_object(hud.production_channel).is_same(channel)
	assert_int(hud.local_team).is_equal(2)
	assert_bool(hud.has_module(&"team_of")).is_true()
	assert_bool(hud.has_module(&"selection")).is_false()
	assert_array(Array(hud.warnings)).is_empty()
	# A null clears one module and keeps the others.
	assert_bool(hud.bind({"economy": null})).is_true()
	assert_object(hud.economy).is_null()
	assert_object(hud.population).is_same(population)
	assert_int(emitted[0]).is_equal(2)


## #413: the selection panel's catalog (names and icons) and kind_of (the kind of an entity).
func test_bind_sets_the_catalog_and_kind_of() -> void:
	var hud := _context()
	var catalog := Catalog.new()
	var kind_of := func(_id: int) -> StringName: return &"archer"
	assert_bool(hud.bind({"catalog": catalog, "kind_of": kind_of})).is_true()
	assert_object(hud.catalog).is_same(catalog)
	assert_bool(hud.has_module(&"kind_of")).is_true()
	assert_bool(hud.bind({"catalog": EconomyModule.new(), "kind_of": 3})).is_false()
	assert_object(hud.catalog).is_same(catalog)
	assert_int(hud.warnings.size()).is_equal(2)


func test_bind_skips_unknown_keys_and_wrong_types_with_a_warning() -> void:
	var hud := _context()
	var economy := EconomyModule.new()
	var stray: Node = auto_free(Node.new())
	assert_bool(hud.bind({"economy": economy, "ecconomy": economy, "population": stray, "local_team": "zero"})).is_false()
	assert_object(hud.economy).is_same(economy)
	assert_object(hud.population).is_null()
	assert_int(hud.local_team).is_equal(0)
	assert_int(hud.warnings.size()).is_equal(3)
	assert_str(hud.warnings[0]).contains("unknown module \"ecconomy\"")
	assert_str(hud.warnings[1]).contains("\"population\" cannot be a Node")
	assert_str(hud.warnings[2]).contains("\"local_team\" cannot be")


func test_require_warns_once_per_widget_and_module() -> void:
	var hud := _context()
	var needs: Array[StringName] = [&"economy", &"population"]
	assert_bool(hud.require("ResourceBar", needs)).is_false()
	assert_bool(hud.require("ResourceBar", needs)).is_false()
	assert_int(hud.warnings.size()).is_equal(2)
	assert_str(hud.warnings[0]).contains("ResourceBar").contains("economy").contains("bind({\"economy\"")
	assert_str(hud.warnings[1]).contains("ResourceBar").contains("population")
	# Another widget missing the same module gets its own warning.
	var economy_only: Array[StringName] = [&"economy"]
	hud.require("SelectionPanel", economy_only)
	assert_int(hud.warnings.size()).is_equal(3)
	hud.bind({"economy": EconomyModule.new(), "population": PopulationModule.new()})
	assert_bool(hud.require("ResourceBar", needs)).is_true()


func test_widgets_find_their_context_by_path_or_ancestor() -> void:
	var root: Control = auto_free(Control.new())
	var hud := HudContext.new()
	hud.name = "Hud"
	root.add_child(hud)
	var inner := Control.new()
	hud.add_child(inner)
	var widget := Control.new()
	inner.add_child(widget)
	var outside := Control.new()
	root.add_child(outside)
	add_child(root)
	assert_object(HudContext.find_for(widget)).is_same(hud)
	assert_object(HudContext.find_for(outside, ^"../Hud")).is_same(hud)
	# No context: null (with a warning), never a crash.
	assert_object(HudContext.find_for(outside)).is_null()
	assert_object(HudContext.find_for(widget, ^"../../..")).is_null()  # the root, not a context


func test_the_context_is_a_full_rect_that_lets_the_mouse_through_with_the_neutral_theme() -> void:
	var hud := _context()
	assert_int(hud.mouse_filter).is_equal(Control.MOUSE_FILTER_IGNORE)
	assert_float(hud.anchor_right).is_equal(1.0)
	assert_float(hud.anchor_bottom).is_equal(1.0)
	assert_object(hud.theme).is_not_null()
	assert_str(hud.theme.resource_path).is_equal(HudContext.DEFAULT_THEME)
	assert_bool(hud.theme.has_color(&"font_color", &"HudWarningLabel")).is_true()
