extends GdUnitTestSuite
## #188: the driver's world and its accumulator agree on the tick rate, even when the world is
## created (here by get_tick) before TickRate is set.


func test_tick_rate_set_after_early_world_access_drives_the_world() -> void:
	var driver: SimulationDriver = auto_free(SimulationDriver.new())
	driver.get_tick()
	driver.TickRate = 60.0
	driver._process(1.0 / 60.0 + 0.0001)
	assert_float(driver.get_step_seconds()).is_equal_approx(1.0 / 60.0, 0.000001)
	# One 60 Hz frame is one step; a 30 Hz accumulator would run none.
	assert_int(driver.get_tick()).is_equal(1)


func test_tick_rate_set_before_world_access_still_applies() -> void:
	var driver: SimulationDriver = auto_free(SimulationDriver.new())
	driver.TickRate = 60.0
	driver._process(1.0 / 60.0 + 0.0001)
	assert_int(driver.get_tick()).is_equal(1)
