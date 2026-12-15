extends GdUnitTestSuite
## M1-06: BaseEntity resolves components by type (C-22), never by node name.

class Health extends BaseComponent:
	pass


var entity: BaseEntity


func before_test() -> void:
	entity = BaseEntity.new()
	var container := Node.new()
	container.name = "Components"
	entity.add_child(container)
	add_child(entity)


func after_test() -> void:
	remove_child(entity)
	entity.free()


func _add(component: Node, node_name: String) -> Node:
	component.name = node_name
	entity.get_node("Components").add_child(component)
	return component


func test_finds_by_class_and_base_class() -> void:
	var melee := _add(MeleeAttackComponent.new(), "Weapon")
	var damageable := _add(Health.new(), "Health")
	assert_object(entity.get_component(MeleeAttackComponent)).is_same(melee)
	assert_object(entity.get_component(AttackComponent)).is_same(melee)
	assert_object(entity.get_component(BaseComponent)).is_same(melee)
	assert_object(entity.get_component(Health)).is_same(damageable)


func test_renaming_does_not_change_the_result() -> void:
	var damageable := _add(Health.new(), "HealthComponent")
	damageable.name = "SomethingElseEntirely"
	assert_object(entity.get_component(Health)).is_same(damageable)


func test_first_match_in_scene_order_wins() -> void:
	var first := _add(MeleeAttackComponent.new(), "B")
	_add(ProjectileAttackComponent.new(), "A")
	assert_object(entity.get_component(AttackComponent)).is_same(first)


func test_missing_components_return_null_and_has_component_agrees() -> void:
	_add(Health.new(), "Health")
	assert_object(entity.get_component(SelectableComponent)).is_null()
	assert_bool(entity.has_component(SelectableComponent)).is_false()
	assert_bool(entity.has_component(Health)).is_true()
	assert_object(entity.get_component(null)).is_null()
	assert_bool(entity.has_component(null)).is_false()
	var bare: BaseEntity = auto_free(BaseEntity.new())
	assert_object(bare.get_component(Health)).is_null()


func test_soldier_selectable_resolves_after_rename() -> void:
	var soldier: UnitEntity = (load("res://demo/common/scenes/entities/units/soldier.tscn") as PackedScene).instantiate()
	add_child(soldier)
	var selectable := soldier.get_component(SelectableComponent)
	assert_object(selectable).is_not_null()
	selectable.name = "Clickable"
	assert_object(soldier.get_component(SelectableComponent)).is_same(selectable)
	assert_bool(soldier.has_component(SelectableComponent)).is_true()
	remove_child(soldier)
	soldier.free()


func test_no_string_component_lookup_remains() -> void:
	var pattern := RegEx.create_from_string("(get|has)_component\\(\\s*\"")
	var offenders: Array[String] = []
	for root: String in ["res://addons/cohors", "res://demo"]:
		_scan(root, pattern, offenders)
	assert_array(offenders).is_empty()


func _scan(dir_path: String, pattern: RegEx, offenders: Array[String]) -> void:
	for file in DirAccess.get_files_at(dir_path):
		if file.ends_with(".gd") and pattern.search(FileAccess.get_file_as_string(dir_path.path_join(file))) != null:
			offenders.append(dir_path.path_join(file))
	for sub in DirAccess.get_directories_at(dir_path):
		_scan(dir_path.path_join(sub), pattern, offenders)
