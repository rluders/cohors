extends GdUnitTestSuite
## #398: configuration warnings on the public Cohors nodes (the scene tree's warning icon), their quick
## fixes with undo, and the headless validation of every scene. Each rule has a broken setup that warns
## and the fixed setup that does not. Nodes are built as a saved scene would hold them (children owned by
## the scene root) and never enter the tree, as in the editor's scene and in validate_project.

const SceneTemplates := preload("res://addons/cohors/editor/templates/scene_templates.gd")
const VALIDATE_PROJECT := "res://addons/cohors/editor/validate_project.gd"
const TEMPLATES := "user://test_node_warnings"


func after_test() -> void:
	_remove_tree(TEMPLATES)


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	for file in dir.get_files():
		dir.remove(file)
	DirAccess.remove_absolute(path)


## `node` under `parent`, owned by the scene root `root` (as in a saved scene).
func _child(parent: Node, node: Node, root: Node, node_name := "") -> Node:
	if not node_name.is_empty():
		node.name = node_name
	parent.add_child(node)
	node.owner = root
	return node


## A scene rooted at `entity` with an empty Components node.
func _entity(entity: Node) -> Node:
	auto_free(entity)
	_child(entity, Node.new(), entity, "Components")
	return entity


func _component(entity: Node, component: Node) -> Node:
	return _child(entity.get_node("Components"), component, entity, component.get_script().get_global_name())


func _channel(domain: StringName) -> EventChannel:
	var channel := EventChannel.new()
	channel.domain = domain
	return channel


func _warnings(node: Node) -> String:
	return "\n".join(node._get_configuration_warnings())


# --- components ---

func test_a_component_whose_owner_is_not_an_entity_warns() -> void:
	var root: Node3D = auto_free(Node3D.new())
	var container := _child(root, Node.new(), root, "Components")
	var attack := _child(container, AttackComponent.new(), root, "Attack")
	assert_str(_warnings(attack)).contains("owner is not an entity")
	var unit := _entity(UnitEntity.new())
	_component(unit, DamageableComponent.new())
	var fixed := _component(unit, AttackComponent.new())
	assert_array(fixed._get_configuration_warnings()).is_empty()


func test_a_component_outside_the_components_node_warns() -> void:
	var unit := _entity(UnitEntity.new())
	var damageable := _child(unit, DamageableComponent.new(), unit, "Damageable")
	assert_str(_warnings(damageable)).contains("not under its entity's Components node")
	damageable.reparent(unit.get_node("Components"))
	damageable.owner = unit
	assert_array(damageable._get_configuration_warnings()).is_empty()


func test_the_other_components_warn_too() -> void:
	# Tool scripts since #398, so the base rule reaches them in the editor.
	var root: Node3D = auto_free(Node3D.new())
	var container := _child(root, Node.new(), root, "Components")
	for component: Node in [ProductionComponent.new(), CollectableComponent.new(), DamageableComponent.new()]:
		_child(container, component, root)
		assert_str(_warnings(component)).contains("owner is not an entity")
		assert_bool(component.get_script().is_tool()).is_true()


func test_a_selectable_needs_an_entity_and_a_root_entity() -> void:
	var plain: Node2D = auto_free(Node2D.new())
	var container := _child(plain, Node.new(), plain, "Components")
	var stray := _child(container, SelectableComponent.new(), plain, "Selectable")
	assert_str(_warnings(stray)).contains("not under the Components node of an entity")
	assert_array(NodeQuickFix.fixes_of(stray)).is_empty()
	# Its owner may be a map that holds the unit inline: only its entity matters.
	var map: Node2D = auto_free(Node2D.new())
	var unit := _child(map, UnitEntity2D.new(), map, "Unit")
	var selectable := _child(_child(unit, Node.new(), map, "Components"), SelectableComponent.new(), map, "Selectable")
	assert_str(_warnings(selectable)).contains("root_entity is empty")
	var fixes := NodeQuickFix.fixes_of(selectable)
	assert_int(fixes.size()).is_equal(1)
	assert_object(fixes[0]["value"]).is_same(unit)
	selectable.root_entity = unit
	assert_array(selectable._get_configuration_warnings()).is_empty()
	assert_array(NodeQuickFix.fixes_of(selectable)).is_empty()


func test_an_attack_without_a_damageable_warns_and_offers_to_add_it() -> void:
	for unit: Node in [_entity(UnitEntity.new()), _entity(UnitEntity2D.new())]:
		var attack := _component(unit, MeleeAttackComponent.new())
		assert_str(_warnings(attack)).contains("no DamageableComponent")
		var fixes := NodeQuickFix.fixes_of(attack)
		assert_int(fixes.size()).is_equal(1)
		assert_str(fixes[0]["label"]).is_equal("Add the missing DamageableComponent")
		_component(unit, DamageableComponent.new())
		assert_array(attack._get_configuration_warnings()).is_empty()
		assert_array(NodeQuickFix.fixes_of(attack)).is_empty()


func test_a_projectile_attack_needs_its_projectile() -> void:
	var unit := _entity(UnitEntity.new())
	_component(unit, DamageableComponent.new())
	var attack := _component(unit, ProjectileAttackComponent.new()) as ProjectileAttackComponent
	assert_str(_warnings(attack)).contains("projectile is empty")
	attack.projectile = ProjectileData.new()
	assert_array(attack._get_configuration_warnings()).is_empty()


func test_a_shield_without_a_damageable_warns_and_offers_to_add_it() -> void:
	var unit := _entity(BuildingEntity.new())
	var shield := _component(unit, ShieldComponent.new())
	assert_str(_warnings(shield)).contains("no DamageableComponent")
	assert_int(NodeQuickFix.fixes_of(shield).size()).is_equal(1)
	_component(unit, DamageableComponent.new())
	assert_array(shield._get_configuration_warnings()).is_empty()


func test_the_add_component_fix_needs_the_entity_to_be_the_edited_scene() -> void:
	# An entity instanced in a map: a new component there would be saved in the map, not in the unit.
	var map: Node3D = auto_free(Node3D.new())
	var unit := _child(map, UnitEntity.new(), map, "Unit")
	_child(unit, Node.new(), unit, "Components")
	var attack := _child(unit.get_node("Components"), AttackComponent.new(), unit, "Attack")
	assert_str(_warnings(attack)).contains("no DamageableComponent")
	assert_array(NodeQuickFix.fixes_of(attack)).is_empty()


# --- entities ---

func test_a_unit_without_a_team_warns() -> void:
	for unit: Node in [_entity(UnitEntity.new()), _entity(UnitEntity2D.new())]:
		unit.team = Ownership.NEUTRAL
		assert_str(_warnings(unit)).contains("team is NEUTRAL")
		unit.team = Ownership.MAX_TEAM + 1
		assert_str(_warnings(unit)).contains("is not a valid owner")
		unit.team = 1
		assert_array(unit._get_configuration_warnings()).is_empty()


func test_buildings_and_resources_may_be_neutral_but_not_out_of_range() -> void:
	for entity: Node in [_entity(BuildingEntity.new()), _entity(BuildingEntity2D.new()), _entity(ResourceEntity.new()),
			_entity(ResourceEntity2D.new())]:
		entity.team = Ownership.NEUTRAL
		assert_array(entity._get_configuration_warnings()).is_empty()
		entity.team = -5
		assert_str(_warnings(entity)).contains("team -5 is not a valid owner")


func test_a_unit_warns_about_its_profiles() -> void:
	var unit := _entity(UnitEntity2D.new()) as UnitEntity2D
	var movement := MovementProfile.new()
	movement.max_speed = 0.0
	unit.movement_profile = movement
	assert_str(_warnings(unit)).contains("movement_profile: max_speed must be greater than 0")
	movement.max_speed = 100.0
	var navigation := NavigationProfile.new()
	navigation.dimension = SpatialDimension.DIM_3D
	unit.navigation_profile = navigation
	assert_str(_warnings(unit)).contains("navigation_profile is a 3D profile on a 2D unit")
	navigation.dimension = SpatialDimension.DIM_2D
	assert_array(unit._get_configuration_warnings()).is_empty()


# --- presenters and managers ---

func test_presenters_without_their_combat_channel_warn_and_take_the_scenes() -> void:
	for presenter: Node in [CombatFx2D.new(), CombatFx3D.new(), BattlefieldMarks2D.new(), BattlefieldMarks3D.new()]:
		var world: Node = auto_free(Node3D.new())
		_child(world, presenter, world, "Presenter")
		assert_str(_warnings(presenter)).contains("combat_channel is empty")
		assert_array(NodeQuickFix.fixes_of(presenter)).is_empty()  # no combat channel in the scene to offer
		var unit := _child(world, UnitEntity.new(), world, "Unit")
		var damageable := _child(_child(unit, Node.new(), world, "Components"), DamageableComponent.new(), world, "Damageable")
		var combat := _channel(&"combat")
		damageable.event_channel = combat
		var fixes := NodeQuickFix.fixes_of(presenter)
		assert_int(fixes.size()).is_equal(1)
		assert_object(fixes[0]["value"]).is_same(combat)
		presenter.combat_channel = _channel(&"orders")
		assert_str(_warnings(presenter)).contains("carries 'orders' events, not 'combat'")
		presenter.combat_channel = combat
		assert_array(presenter._get_configuration_warnings()).is_empty()


func test_route_markers_need_selection_and_order_channels() -> void:
	for markers: Node in [auto_free(RouteMarkers2D.new()), auto_free(RouteMarkers3D.new())]:
		assert_str(_warnings(markers)).contains("selection_events is empty").contains("order_events is empty")
		markers.selection_events = _channel(&"selection")
		markers.order_events = _channel(&"orders")
		assert_array(markers._get_configuration_warnings()).is_empty()


func test_selection_and_command_managers_need_the_selection_channel() -> void:
	var world: Node = auto_free(Node.new())
	var selection := _child(world, SelectionManager.new(), world, "SelectionManager") as SelectionManager
	var command := _child(world, CommandManager.new(), world, "CommandManager") as CommandManager
	assert_str(_warnings(selection)).contains("selection_events is empty")
	assert_str(_warnings(command)).contains("selection_events is empty")
	var channel := _channel(&"selection")
	selection.selection_events = channel
	# The command manager is offered the channel the selection manager already uses.
	var fixes := NodeQuickFix.fixes_of(command)
	assert_int(fixes.size()).is_equal(1)
	assert_str(fixes[0]["label"]).contains("selection event channel")
	assert_object(fixes[0]["value"]).is_same(channel)
	command.selection_events = channel
	assert_array(selection._get_configuration_warnings()).is_empty()
	assert_array(command._get_configuration_warnings()).is_empty()
	command.order_events = _channel(&"combat")
	assert_str(_warnings(command)).contains("carries 'combat' events, not 'orders'")


func test_a_movement_system_needs_a_backend() -> void:
	var world: Node = auto_free(Node.new())
	var movement := _child(world, MovementSystem.new(), world, "MovementSystem") as MovementSystem
	assert_str(_warnings(movement)).contains("navigation_backend is empty")
	movement.navigation_profile = NavigationProfile.new()
	assert_str(_warnings(movement)).contains("navigation_profile is set but navigation_backend is empty")
	movement.navigation_backend = _child(world, Node.new(), world, "NavigationBackend")
	assert_array(movement._get_configuration_warnings()).is_empty()
	movement.navigation_profile.cell_size = 0.0
	assert_str(_warnings(movement)).contains("navigation_profile: cell_size must be greater than 0")


func test_a_state_machine_needs_an_initial_child_state() -> void:
	var unit: Node = auto_free(Node.new())
	var machine := _child(unit, StateMachine.new(), unit, "StateMachine") as StateMachine
	assert_array(machine._get_configuration_warnings()).is_empty()  # no states yet: nothing to start
	var idle := _child(machine, State.new(), unit, "Idle") as State
	assert_str(_warnings(machine)).contains("initial_state is empty")
	var fixes := NodeQuickFix.fixes_of(machine)
	assert_int(fixes.size()).is_equal(1)
	assert_object(fixes[0]["value"]).is_same(idle)
	machine.initial_state = _child(unit, State.new(), unit, "Elsewhere")
	assert_str(_warnings(machine)).contains("is not a child of this StateMachine")
	machine.initial_state = idle
	assert_array(machine._get_configuration_warnings()).is_empty()


func test_camera_minimap_and_fog_need_their_wiring() -> void:
	var rig: CameraController = auto_free(CameraController.new())
	assert_str(_warnings(rig)).contains("camera is empty")
	_child(rig, Camera3D.new(), rig, "Camera3D")
	assert_array(rig._get_configuration_warnings()).is_empty()
	var vision: VisionManager = auto_free(VisionManager.new())
	var minimap: Minimap = auto_free(Minimap.new())
	assert_str(_warnings(minimap)).contains("vision_manager is empty").contains("no FogOfWarTexture child")
	minimap.vision_manager = vision
	_child(minimap, TextureRect.new(), minimap, "FogOfWarTexture")
	assert_array(minimap._get_configuration_warnings()).is_empty()
	var fog: FogOfWarManager = auto_free(FogOfWarManager.new())
	assert_str(_warnings(fog)).contains("vision_manager is empty")
	fog.vision_manager = vision
	assert_array(fog._get_configuration_warnings()).is_empty()


func test_the_shipped_vision_manager_prefab_has_no_warning() -> void:
	# The default fog size used to warn, and named no fix: it is a valid size.
	var manager: Node = auto_free((load("res://addons/cohors/features/vision/vision_manager.tscn") as PackedScene).instantiate())
	assert_array(manager._get_configuration_warnings()).is_empty()


# --- quick fixes with undo ---

func test_adding_the_missing_component_is_one_undoable_action() -> void:
	var unit := _entity(UnitEntity.new())
	var attack := _component(unit, AttackComponent.new())
	var undo := UndoRedo.new()
	assert_bool(NodeQuickFix.apply(attack, NodeQuickFix.fixes_of(attack)[0], undo)).is_true()
	var damageable := BaseComponent.find_on(unit, DamageableComponent)
	assert_object(damageable).is_not_null()
	assert_object(damageable.owner).is_same(unit)
	assert_str(damageable.name).is_equal("DamageableComponent")
	assert_array(attack._get_configuration_warnings()).is_empty()
	assert_bool(undo.undo()).is_true()
	assert_object(BaseComponent.find_on(unit, DamageableComponent)).is_null()
	assert_str(_warnings(attack)).contains("no DamageableComponent")
	assert_bool(undo.redo()).is_true()
	assert_object(BaseComponent.find_on(unit, DamageableComponent)).is_same(damageable)
	undo.free()


func test_the_add_component_fix_makes_the_components_node_when_missing() -> void:
	var unit: UnitEntity = auto_free(UnitEntity.new())
	var undo := UndoRedo.new()
	var fix := NodeWarnings.add_component_fix(unit, DamageableComponent)
	assert_bool(NodeQuickFix.apply(unit, fix, undo)).is_true()
	assert_object(unit.get_node("Components").owner).is_same(unit)
	assert_object(BaseComponent.find_on(unit, DamageableComponent)).is_not_null()
	undo.undo()
	assert_object(unit.get_node_or_null("Components")).is_null()
	undo.free()


func test_assigning_a_channel_is_one_undoable_action() -> void:
	var world: Node = auto_free(Node.new())
	var selection := _child(world, SelectionManager.new(), world, "SelectionManager") as SelectionManager
	var command := _child(world, CommandManager.new(), world, "CommandManager") as CommandManager
	selection.selection_events = _channel(&"selection")
	var undo := UndoRedo.new()
	assert_bool(NodeQuickFix.apply(command, NodeQuickFix.fixes_of(command)[0], undo)).is_true()
	assert_object(command.selection_events).is_same(selection.selection_events)
	assert_array(command._get_configuration_warnings()).is_empty()
	undo.undo()
	assert_object(command.selection_events).is_null()
	assert_bool(NodeQuickFix.apply(command, {"label": "nothing"}, undo)).is_false()
	undo.free()


func test_the_inspector_box_lists_the_fixes_and_applies_them() -> void:
	var unit := _entity(UnitEntity.new())
	var attack := _component(unit, AttackComponent.new())
	var undo := UndoRedo.new()
	var applied := [0]
	var box: Control = auto_free(NodeQuickFix.build_panel(attack, undo, func() -> void: applied[0] += 1))
	var button := box.get_child(1) as Button
	assert_str(button.text).is_equal("Add the missing DamageableComponent")
	button.pressed.emit()
	assert_int(applied[0]).is_equal(1)
	assert_object(BaseComponent.find_on(unit, DamageableComponent)).is_not_null()
	assert_object(NodeQuickFix.build_panel(attack, undo)).is_null()
	undo.free()


# --- scenes ---

func test_every_demo_scene_has_no_warning() -> void:
	var scenes := CohorsValidation.find_scene_paths()
	assert_bool(scenes.has("res://demo/launcher.tscn")).is_true()
	for path in scenes:
		assert_bool(path.begins_with("res://addons/")).is_false()
		var results := CohorsValidation.validate_scene(path)
		assert_array(results).override_failure_message("%s:\n%s" % [path, "\n".join(results.map(func(r: Dictionary) -> String: return CohorsValidation.format(r)))]).is_empty()


func test_every_scene_template_has_no_warning() -> void:
	var written := 0
	for dimension in [2, 3]:
		for kind in SceneTemplates.KINDS:
			for attack in ([SceneTemplates.MELEE, SceneTemplates.RANGED] if kind == SceneTemplates.UNIT else [SceneTemplates.MELEE]):
				var folder := TEMPLATES.path_join("%s_%d_%s" % [kind, dimension, attack])
				var result := SceneTemplates.write(kind, {"name": "Template", "dimension": dimension, "attack": attack, "folder": folder})
				assert_str(result["error"]).is_empty()
				for path: String in result["files"]:
					if path.get_extension() != "tscn":
						continue
					written += 1
					var results := CohorsValidation.validate_scene(path)
					assert_array(results).override_failure_message("%s:\n%s" % [path, "\n".join(results.map(func(r: Dictionary) -> String: return CohorsValidation.format(r)))]).is_empty()
	assert_int(written).is_greater_equal(10)


func test_validate_nodes_reports_each_warning_with_its_node_path() -> void:
	var unit := _entity(UnitEntity.new())
	unit.team = Ownership.NEUTRAL
	_component(unit, AttackComponent.new())
	var results := CohorsValidation.validate_nodes(unit)
	assert_int(results.size()).is_equal(2)
	assert_str(results[0]["source"]).is_equal(".")
	assert_str(results[1]["source"]).is_equal("Components/AttackComponent")
	assert_int(results[1]["severity"]).is_equal(ModuleRegistry.Severity.ERROR)


func test_the_headless_command_fails_on_a_scene_with_a_warning() -> void:
	var godot := OS.get_executable_path()
	var project := ProjectSettings.globalize_path("res://")
	DirAccess.make_dir_recursive_absolute(TEMPLATES)
	var unit := _entity(UnitEntity.new())
	_component(unit, AttackComponent.new())
	var scene := PackedScene.new()
	scene.pack(unit)
	var broken := TEMPLATES.path_join("broken_unit.tscn")
	assert_int(ResourceSaver.save(scene, broken)).is_equal(OK)
	var output := []
	assert_int(OS.execute(godot, ["--headless", "--path", project, "--script", VALIDATE_PROJECT, "--", broken], output)).is_equal(1)
	assert_str("\n".join(output)).contains("broken_unit.tscn:Components/AttackComponent").contains("no DamageableComponent")
	_component(unit, DamageableComponent.new())
	scene.pack(unit)
	assert_int(ResourceSaver.save(scene, broken)).is_equal(OK)
	output.clear()
	assert_int(OS.execute(godot, ["--headless", "--path", project, "--script", VALIDATE_PROJECT, "--", broken], output)).is_equal(0)
	assert_str("\n".join(output)).contains("1 scenes").not_contains("error: [")
