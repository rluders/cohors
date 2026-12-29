extends GdUnitTestSuite
## #406: EconomyModule team stocks and the stock_changed signal (one per change, nothing for no change).
## #493: stock_capacity_changed, only when the capacity really changes.

var changes: Array = []


func _make() -> EconomyModule:
	changes.clear()
	var economy := EconomyModule.new()
	economy.stock_changed.connect(func(stock: int, type: String, amount: int, delta: int) -> void:
		changes.append([stock, type, amount, delta]))
	return economy


func test_a_team_stock_is_created_once() -> void:
	var economy := _make()
	assert_int(economy.stock_of_team(0)).is_equal(-1)
	var stock: int = economy.create_team_stock(0, 100)
	assert_int(stock).is_not_equal(-1)
	assert_int(economy.stock_of_team(0)).is_equal(stock)
	assert_int(economy.team_of_stock(stock)).is_equal(0)
	assert_int(economy.stock_capacity(stock)).is_equal(100)
	# A second create for the same team is refused and leaves the first in place.
	assert_int(economy.create_team_stock(0, 50)).is_equal(-1)
	assert_int(economy.stock_of_team(0)).is_equal(stock)
	assert_int(economy.stock_capacity(stock)).is_equal(100)
	# Another team gets its own; a negative team gets none.
	var other: int = economy.create_team_stock(1, -1)
	assert_int(other).is_not_equal(stock)
	assert_int(economy.stock_of_team(1)).is_equal(other)
	assert_int(economy.stock_capacity(other)).is_equal(2147483647)
	assert_int(economy.create_team_stock(-1, 10)).is_equal(-1)


func test_handle_stocks_are_unchanged_and_have_no_team() -> void:
	var economy := _make()
	var stock: int = economy.create_stock(-1)
	assert_int(economy.team_of_stock(stock)).is_equal(-1)
	assert_int(economy.team_of_stock(99)).is_equal(-1)
	assert_int(economy.deposit(stock, "gold", 5)).is_equal(5)
	assert_int(economy.stock_amount(stock, "gold")).is_equal(5)
	assert_array(changes).is_equal([[stock, "gold", 5, 5]])


func test_deposit_and_withdraw_each_signal_once() -> void:
	var economy := _make()
	var stock: int = economy.create_team_stock(0, -1)
	economy.deposit(stock, "gold", 30)
	assert_array(changes).is_equal([[stock, "gold", 30, 30]])
	economy.withdraw(stock, "gold", 12)
	assert_array(changes).is_equal([[stock, "gold", 30, 30], [stock, "gold", 18, -12]])


func test_capacity_and_holdings_limits_signal_what_changed() -> void:
	var economy := _make()
	var stock: int = economy.create_team_stock(0, 50)
	economy.deposit(stock, "gold", 40)
	assert_int(economy.deposit(stock, "gold", 25)).is_equal(10)
	assert_int(economy.withdraw(stock, "gold", 80)).is_equal(50)
	assert_array(changes).is_equal([[stock, "gold", 40, 40], [stock, "gold", 50, 10], [stock, "gold", 0, -50]])


func test_nothing_is_signalled_when_nothing_changes() -> void:
	var economy := _make()
	var stock: int = economy.create_team_stock(0, 20)
	economy.deposit(stock, "gold", 20)
	changes.clear()
	assert_int(economy.deposit(stock, "gold", 5)).is_equal(0)  # full
	assert_int(economy.deposit(stock, "gold", 0)).is_equal(0)
	assert_int(economy.deposit(stock, "gold", -3)).is_equal(0)
	assert_int(economy.withdraw(stock, "wood", 5)).is_equal(0)  # holds none
	assert_int(economy.withdraw(stock, "gold", 0)).is_equal(0)
	assert_int(economy.deposit(99, "gold", 5)).is_equal(0)  # unknown handle
	assert_bool(economy.set_stock_capacity(stock, 100)).is_true()  # capacity is not an amount
	assert_array(changes).is_empty()


func test_extract_into_signals_the_stock() -> void:
	var economy := _make()
	var node := EntityId.pack(1, 1)
	economy.add_node(node, "gold", 100)
	var stock: int = economy.create_team_stock(2, 30)
	assert_int(economy.extract_into(node, "gold", stock, 50, EntityId.INVALID, -1)).is_equal(30)
	assert_int(economy.extract_into(node, "gold", stock, 50, EntityId.INVALID, -1)).is_equal(0)
	assert_array(changes).is_equal([[stock, "gold", 30, 30]])


func test_stock_capacity_changed_fires_only_on_a_real_change() -> void:
	var economy := _make()
	var capacities: Array = []
	economy.stock_capacity_changed.connect(func(stock: int, capacity: int) -> void:
		capacities.append([stock, capacity]))
	var stock: int = economy.create_team_stock(0, 1000)
	var other: int = economy.create_stock(-1)
	assert_array(capacities).is_empty()  # creating a stock is not a change
	assert_bool(economy.set_stock_capacity(stock, 1000)).is_true()  # the same value
	assert_array(capacities).is_empty()
	assert_bool(economy.set_stock_capacity(stock, 2000)).is_true()
	assert_bool(economy.set_stock_capacity(stock, 2000)).is_true()
	assert_bool(economy.set_stock_capacity(stock, -1)).is_false()  # refused
	assert_bool(economy.set_stock_capacity(99, 10)).is_false()  # unknown handle
	assert_bool(economy.set_stock_capacity(other, 2147483647)).is_true()  # already unlimited
	assert_bool(economy.set_stock_capacity(other, 300)).is_true()
	assert_array(capacities).is_equal([[stock, 2000], [other, 300]])
	assert_int(economy.team_of_stock(stock)).is_equal(0)
	assert_array(changes).is_empty()  # a capacity change is not an amount change
