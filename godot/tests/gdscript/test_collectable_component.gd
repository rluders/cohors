extends GdUnitTestSuite
## M6-04: CollectableComponent over the C# economy (C-17): old signals and E-05 events.

var received: Array[GameEvent] = []


func _make(amount: int = 100, channel: EventChannel = null) -> CollectableComponent:
	var component := CollectableComponent.new()
	component.resource_amount = amount
	component.channel = channel
	add_child(component)
	auto_free(component)
	return component


func test_partial_over_and_depleted_collection() -> void:
	var c := _make(100)
	assert_int(c.collect(30)).is_equal(30)
	assert_int(c.resource_amount).is_equal(70)
	assert_int(c.collect(500)).is_equal(70)
	assert_bool(c.is_depleted).is_true()
	assert_int(c.collect(1)).is_equal(0)


func test_zero_and_negative_amounts() -> void:
	var c := _make(10)
	assert_int(c.collect(0)).is_equal(0)
	assert_int(c.collect(-4)).is_equal(0)
	assert_int(c.resource_amount).is_equal(10)


func test_old_signals_still_fire() -> void:
	var c := _make(50)
	var collected: Array[int] = []
	var depleted := [0]
	c.on_collected.connect(func(amount: int) -> void: collected.append(amount))
	c.on_depleted.connect(func() -> void: depleted[0] += 1)
	c.collect(20)
	c.collect(100)
	c.collect(5)
	assert_array(collected).contains_exactly([20, 30])
	assert_int(depleted[0]).is_equal(1)


func test_two_collectors_share_one_economy() -> void:
	var c := _make(100)
	var a := c.collect(70, EntityId.pack(10, 1))
	var b := c.collect(70, EntityId.pack(11, 1))
	assert_int(a + b).is_equal(100)
	assert_int(b).is_equal(30)


func test_events_carry_ids_and_amounts() -> void:
	var channel := EventChannel.new()
	channel.warn_without_listeners = false
	channel.subscribe(func(event: GameEvent) -> void: received.append(event))
	received.clear()
	var c := _make(40, channel)
	var worker := EntityId.pack(10, 1)
	c.collect(15, worker)
	c.collect(100, worker)
	c.collect(1, worker)
	assert_int(received.size()).is_equal(3)
	assert_str(received[0].name).is_equal(GameEvents.RESOURCE_COLLECTED)
	assert_int(received[0].subject).is_equal(c.get_node_id())
	assert_int(received[0].other).is_equal(worker)
	assert_int(received[0].payload["amount"]).is_equal(15)
	assert_int(received[0].payload["remaining"]).is_equal(25)
	assert_int(received[1].payload["amount"]).is_equal(25)
	assert_str(received[2].name).is_equal(GameEvents.RESOURCE_DEPLETED)
	assert_int(received[2].subject).is_equal(c.get_node_id())


func test_collect_into_stock_respects_capacity() -> void:
	var c := _make(100)
	var economy: RefCounted = c._economy
	var stock: int = economy.create_stock(30)
	assert_int(c.collect_into(stock, 50)).is_equal(30)
	assert_int(c.resource_amount).is_equal(70)
	assert_int(economy.stock_amount(stock, "gold")).is_equal(30)
	assert_int(c.collect_into(stock, 50)).is_equal(0)


func test_stock_capacity_changes_in_place() -> void:
	var c := _make(100)
	var economy: RefCounted = c._economy
	var stock: int = economy.create_stock(30)
	assert_int(c.collect_into(stock, 50)).is_equal(30)
	assert_bool(economy.set_stock_capacity(stock, 60)).is_true()
	assert_int(economy.stock_capacity(stock)).is_equal(60)
	assert_int(c.collect_into(stock, 50)).is_equal(30)
	assert_bool(economy.set_stock_capacity(stock, 20)).is_true()
	assert_int(economy.stock_amount(stock, "gold")).is_equal(60)
	assert_int(economy.deposit(stock, "gold", 5)).is_equal(0)
	assert_int(c.collect_into(stock, 5)).is_equal(0)
	assert_int(economy.withdraw(stock, "gold", 45)).is_equal(45)
	assert_int(economy.deposit(stock, "gold", 10)).is_equal(5)
	assert_bool(economy.set_stock_capacity(stock, -1)).is_false()
	assert_int(economy.stock_capacity(stock)).is_equal(20)
	assert_bool(economy.set_stock_capacity(stock + 1, 10)).is_false()
	assert_int(economy.stock_capacity(stock + 1)).is_equal(-1)


func test_resource_entity_delegates_to_its_component() -> void:
	var entity := ResourceEntity.new()
	entity.resource_amount = 20
	add_child(entity)
	auto_free(entity)
	assert_int(entity.collect_resources(8)).is_equal(8)
	assert_int(entity.get_remaining_resources()).is_equal(12)
	assert_int(entity.collect_resources(99)).is_equal(12)
	entity.is_collectable = false
	assert_int(entity.collect_resources(1)).is_equal(0)
