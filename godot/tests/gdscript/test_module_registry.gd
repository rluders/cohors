extends GdUnitTestSuite
## M1-05: ModuleSpec and ModuleRegistry (C-05) with E-10 events.

var registry: ModuleRegistry
var channel: EventChannel
var events: Array[GameEvent] = []


func before_test() -> void:
	registry = auto_free(ModuleRegistry.new())
	channel = EventChannel.new()
	events.clear()
	channel.subscribe(func(event: GameEvent) -> void: events.append(event))
	registry.events = channel


func _spec(module_id: StringName, deps: Array[StringName] = []) -> ModuleSpec:
	return ModuleSpec.create(module_id, deps)


func _named(event_name: StringName) -> Array[GameEvent]:
	return events.filter(func(event: GameEvent) -> bool: return event.name == event_name)


func test_valid_spec_raises_module_registered() -> void:
	assert_bool(registry.register(_spec(&"selection"))).is_true()
	assert_object(registry.get_spec(&"selection")).is_not_null()
	assert_int(_named(GameEvents.MODULE_REGISTERED).size()).is_equal(1)
	assert_str(_named(GameEvents.MODULE_REGISTERED)[0].payload["module"]).is_equal("selection")
	assert_array(registry.validate()).is_empty()


func test_duplicate_ids_are_rejected() -> void:
	var first := _spec(&"vision")
	assert_bool(registry.register(first)).is_true()
	assert_bool(registry.register(_spec(&"vision"))).is_false()
	assert_object(registry.get_spec(&"vision")).is_same(first)
	assert_bool(registry.register(_spec(&""))).is_false()
	assert_bool(registry.register(null)).is_false()
	var warnings := _named(GameEvents.MODULE_WARNING)
	assert_int(warnings.size()).is_equal(3)
	assert_str(warnings[0].payload["message"]).contains("duplicate module id 'vision'")


func test_missing_dependency_is_reported_by_id() -> void:
	registry.register(_spec(&"combat", [&"command"]))
	var problems := registry.validate()
	assert_int(problems.size()).is_equal(1)
	assert_str(problems[0]["module"]).is_equal(&"combat")
	assert_str(problems[0]["other"]).is_equal(&"command")
	assert_str(problems[0]["message"]).is_equal("module 'combat' depends on missing module 'command'")
	assert_bool(ModuleRegistry.has_errors(problems)).is_true()
	var warning: GameEvent = _named(GameEvents.MODULE_WARNING)[0]
	assert_str(warning.payload["module"]).is_equal("combat")
	assert_str(warning.payload["other"]).is_equal("command")


func test_a_cycle_is_reported_once() -> void:
	registry.register(_spec(&"c", [&"a"]))
	registry.register(_spec(&"a", [&"b"]))
	registry.register(_spec(&"b", [&"c"]))
	registry.register(_spec(&"d", [&"a"]))
	var problems := registry.validate()
	assert_int(problems.size()).is_equal(1)
	assert_str(problems[0]["message"]).is_equal("dependency cycle: a -> b -> c -> a")
	assert_str(problems[0]["module"]).is_equal(&"a")
	assert_str(problems[0]["other"]).is_equal(&"b")
	assert_array(registry.active_ids()).is_empty()


func test_self_dependency_is_a_cycle() -> void:
	registry.register(_spec(&"loop", [&"loop"]))
	var problems := registry.validate()
	assert_int(problems.size()).is_equal(1)
	assert_str(problems[0]["message"]).is_equal("dependency cycle: loop -> loop")


func test_enable_disable_changes_the_active_set() -> void:
	registry.register(_spec(&"selection"))
	registry.register(_spec(&"command", [&"selection"]))
	registry.register(_spec(&"camera"))
	assert_array(registry.active_ids()).contains_exactly([&"camera", &"selection", &"command"])
	registry.set_enabled(&"selection", false)
	assert_array(registry.active_ids()).contains_exactly([&"camera"])
	var problems := registry.validate()
	assert_int(problems.size()).is_equal(1)
	assert_bool(ModuleRegistry.has_errors(problems)).is_false()
	registry.set_enabled(&"selection", true)
	assert_array(registry.active_ids()).contains_exactly([&"camera", &"selection", &"command"])
	assert_bool(registry.set_enabled(&"unknown", true)).is_false()


func test_order_follows_dependencies_not_registration() -> void:
	registry.register(_spec(&"z_last", [&"m_mid"]))
	registry.register(_spec(&"m_mid", [&"a_first"]))
	registry.register(_spec(&"a_first", [&"zz_base"]))
	registry.register(_spec(&"zz_base"))
	assert_array(registry.active_ids()).contains_exactly([&"zz_base", &"a_first", &"m_mid", &"z_last"])


func test_unknown_backend_is_an_error() -> void:
	var spec := _spec(&"navigation")
	spec.backends = [&"navmesh", &"grid"]
	spec.backend = &"native"
	registry.register(spec)
	var problems := registry.validate()
	assert_str(problems[0]["message"]).is_equal("module 'navigation' selects unknown backend 'native'")


func test_builtin_modules_are_valid() -> void:
	for spec in BuiltinModules.specs():
		assert_bool(registry.register(spec)).is_true()
	assert_array(registry.validate()).is_empty()
	assert_array(registry.active_ids()).contains_exactly([&"selection", &"command", &"combat", &"resource", &"construction", &"vision"])


func test_configuration_warnings_cover_exported_specs() -> void:
	registry.specs = [_spec(&"a", [&"missing"]), _spec(&"a")] as Array[ModuleSpec]
	var warnings := registry._get_configuration_warnings()
	assert_array(warnings).contains(["module 'a' depends on missing module 'missing'", "duplicate module id 'a' was rejected"])
	assert_array(registry.module_ids()).is_empty()
