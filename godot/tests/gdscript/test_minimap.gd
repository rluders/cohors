extends GdUnitTestSuite
## M5-04: the minimap draws markers by EntityId from the registry and the vision backend, with no node per unit.

const MANAGER_SCENE := "res://addons/cohors/features/vision/vision_manager.tscn"
const MINIMAP_SCENE := "res://addons/cohors/features/vision/minimap.tscn"

class Unit extends BaseEntity:
	pass

## Selection state without the picking setup (SelectionManager needs selectable components).
class FakeSelection extends SelectionManager:
	var chosen: Array[int] = []
	func is_selected(id: int) -> bool:
		return chosen.has(id)

class Unit2D extends Node2D:
	var team: int = 0
	var entity_id: int = EntityId.INVALID
	func _ready() -> void:
		var reg := EntityRegistry.find_for(self)
		if reg != null:
			reg.register(self)

var registry: EntityRegistry
var manager: VisionManager
var minimap: Minimap
var selection: FakeSelection


func before_test() -> void:
	registry = EntityRegistry.new()
	add_child(registry)
	manager = load(MANAGER_SCENE).instantiate()
	manager.fog_size = Vector2i(40, 40)
	add_child(manager)
	selection = FakeSelection.new()
	add_child(selection)
	minimap = load(MINIMAP_SCENE).instantiate()
	minimap.vision_manager = manager
	minimap.selection_manager = selection
	add_child(minimap)


func after_test() -> void:
	minimap.free()
	selection.free()
	manager.free()
	registry.free()


func _unit(team: int, at: Vector3, sight: int = 5) -> Unit:
	var unit := Unit.new()
	unit.team = team
	unit.sight_range = sight
	unit.position = at
	add_child(unit)
	return unit


func _update() -> void:
	manager.step_backend()
	minimap.refresh()


func test_marker_count_equals_entities_visible_to_the_team() -> void:
	_unit(0, Vector3(5.5, 0, 5.5), 4)
	_unit(0, Vector3(7.5, 0, 5.5), 4)
	_unit(1, Vector3(35.5, 0, 35.5), 2)
	_update()
	assert_int(minimap.get_marker_count()).is_equal(2)


func test_hidden_enemy_is_not_drawn_until_revealed() -> void:
	var viewer := _unit(0, Vector3(5.5, 0, 5.5), 4)
	var enemy := _unit(1, Vector3(20.5, 0, 5.5), 2)
	_update()
	assert_bool(enemy.is_inside_tree()).is_true() # alive
	assert_array(Array(minimap.get_marker_ids())).not_contains([enemy.entity_id])
	viewer.position = Vector3(17.5, 0, 5.5)
	_update()
	assert_array(Array(minimap.get_marker_ids())).contains([enemy.entity_id])
	assert_int(minimap.get_marker_count()).is_equal(2)


func test_despawn_removes_the_marker() -> void:
	var unit := _unit(0, Vector3(5.5, 0, 5.5), 4)
	_update()
	assert_int(minimap.get_marker_count()).is_equal(1)
	unit.free()
	_update()
	assert_int(minimap.get_marker_count()).is_equal(0)


func test_team_colors_and_selection_markers() -> void:
	var own := _unit(0, Vector3(5.5, 0, 5.5), 8)
	var enemy := _unit(1, Vector3(8.5, 0, 5.5), 2)
	_update()
	assert_that(minimap.get_marker_color(own.entity_id)).is_equal(minimap.team_colors[0])
	assert_that(minimap.get_marker_color(enemy.entity_id)).is_equal(minimap.team_colors[1])
	assert_bool(minimap.is_marker_selected(own.entity_id)).is_false()
	selection.chosen = [own.entity_id]
	minimap.refresh()
	assert_bool(minimap.is_marker_selected(own.entity_id)).is_true()
	assert_bool(minimap.is_marker_selected(enemy.entity_id)).is_false()


func test_positions_are_clamped_to_the_map() -> void:
	assert_that(minimap.world_to_minimap(Vector2(-10, 100))).is_equal(Vector2(0, 1))
	assert_that(minimap.world_to_minimap(Vector2(20, 10))).is_equal(Vector2(0.5, 0.25))


func test_2d_entities_get_markers_too() -> void:
	var unit := Unit2D.new()
	unit.team = 0
	unit.position = Vector2(10.5, 10.5)
	add_child(unit)
	# A 2D entity has no sight range, so it needs a 3D viewer of its team to be tracked as visible.
	_unit(0, Vector3(10.5, 0, 10.5), 3)
	_update()
	assert_int(minimap.get_marker_count()).is_greater_equal(1)


func test_fog_texture_is_the_main_views() -> void:
	_update()
	assert_object(minimap.fog_texture).is_same(manager.get_fog_texture())


func test_no_node_per_unit_and_resolution_is_configurable() -> void:
	var before := minimap.find_children("*", "", true, false).size()
	for i in 50:
		_unit(0, Vector3(5 + i * 0.5, 0, 5), 3)
	_update()
	assert_int(minimap.find_children("*", "", true, false).size()).is_equal(before)
	assert_int(minimap.get_marker_count()).is_equal(50)
	minimap.resolution = Vector2i(128, 64)
	assert_that((minimap.find_child("CombinedViewport") as SubViewport).size).is_equal(Vector2i(128, 64))
