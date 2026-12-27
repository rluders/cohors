extends GdUnitTestSuite
## #444: a GDScript game researches upgrades with UpgradeModule (the face of the C# UpgradeSystem): defined
## from a Dictionary or an UpgradeData, queued as a research item in a building's ProductionComponent, paid from
## the team's EconomyModule stock, and found on the team's living units and on a unit added afterwards.

const TEAM := 0
const RIVAL := 1
const OP_ADD := 0
const RESEARCH_TIME := 1.0
const FOOTMAN := 1 | (1 << 32)
const ARCHER := 2 | (1 << 32)
const RIVAL_UNIT := 3 | (1 << 32)
const LATE_FOOTMAN := 4 | (1 << 32)

var attributes: AttributeBridge
var economy: EconomyModule
var upgrades: UpgradeModule
var armor := -1
## Every signal as [kind, team, upgrade, applications or status].
var log: Array = []
var tick := 0


class Building extends Node:
	var entity_id: int = EntityId.pack(50, 1)


func before_test() -> void:
	log.clear()
	tick = 0
	attributes = AttributeBridge.new()
	assert_str(attributes.configure([{"id": 0, "key": "armor", "default": 0.0, "min": 0.0, "max": 100.0}])).is_empty()
	armor = attributes.get_attribute_id("armor")
	var units := PackedInt64Array([FOOTMAN, ARCHER, RIVAL_UNIT, LATE_FOOTMAN])
	assert_str(attributes.set_base_batch(units, armor, PackedFloat32Array([0.0, 0.0, 0.0, 0.0]))).is_empty()
	economy = EconomyModule.new()
	economy.create_team_stock(TEAM, -1)
	economy.create_team_stock(RIVAL, -1)
	economy.deposit(economy.stock_of_team(TEAM), "gold", 100)
	economy.deposit(economy.stock_of_team(RIVAL), "gold", 100)
	upgrades = UpgradeModule.new()
	assert_str(upgrades.configure(attributes, economy)).is_empty()
	upgrades.upgrade_applied.connect(func(team: int, id: String, n: int) -> void: log.append(["applied", team, id, n]))
	upgrades.upgrade_refused.connect(func(team: int, id: String, status: String) -> void: log.append(["refused", team, id, status]))
	upgrades.upgrade_revoked.connect(func(team: int, id: String) -> void: log.append(["revoked", team, id, 0]))


func _plate_armor() -> Dictionary:
	return {"id": "plate_armor", "cost": {"gold": 60},
		"modifiers": [{"attribute": "armor", "op": OP_ADD, "value": 2.0, "applies_to": "footman"}]}


func _armor_of(entity: int) -> float:
	return attributes.evaluate_batch(PackedInt64Array([entity]), armor)[0]


func _gold(team: int = TEAM) -> int:
	return economy.stock_amount(economy.stock_of_team(team), "gold")


func _step() -> Array[Dictionary]:
	tick += 1
	return upgrades.step(tick)


## A building whose queue researches: a finished item is submitted for the team, and the module steps on the
## same fixed tick as the queue.
func _make_building() -> ProductionComponent:
	var host: Building = auto_free(Building.new())
	var production := ProductionComponent.new()
	production.auto_step = false
	host.add_child(production)
	production.owner = host
	add_child(host)
	production.item_completed.connect(func(key: StringName, _paid: Dictionary) -> void: upgrades.submit(TEAM, String(key)))
	return production


func _run(production: ProductionComponent, seconds: float) -> void:
	var steps := ceili(seconds * 30.0)
	for i in steps:
		production.advance(1.0 / 30.0)
		_step()


func test_research_through_the_queue_pays_and_lands_on_living_and_later_units() -> void:
	assert_str(upgrades.define(_plate_armor())).is_empty()
	assert_str(upgrades.add_entity(FOOTMAN, TEAM, "footman")).is_empty()
	assert_str(upgrades.add_entity(ARCHER, TEAM, "archer")).is_empty()
	assert_str(upgrades.add_entity(RIVAL_UNIT, RIVAL, "footman")).is_empty()
	var production := _make_building()

	assert_bool(production.request_item(&"plate_armor", RESEARCH_TIME)).is_true()
	assert_str(String(production.get_item(0))).is_equal("plate_armor")
	_run(production, RESEARCH_TIME * 0.5)
	assert_bool(upgrades.is_owned(TEAM, "plate_armor")).is_false()
	assert_int(_gold()).is_equal(100)  # paid when the research completes, not before
	_run(production, RESEARCH_TIME)

	assert_array(log).is_equal([["applied", TEAM, "plate_armor", 1]])
	assert_int(_gold()).is_equal(40)
	assert_int(_gold(RIVAL)).is_equal(100)
	assert_float(_armor_of(FOOTMAN)).is_equal(2.0)
	assert_float(_armor_of(ARCHER)).is_equal(0.0)  # the modifier applies to footmen only
	assert_float(_armor_of(RIVAL_UNIT)).is_equal(0.0)
	assert_bool(upgrades.is_owned(TEAM, "plate_armor")).is_true()
	assert_int(upgrades.application_count(TEAM, "plate_armor")).is_equal(1)
	assert_array(Array(upgrades.owned_by(TEAM))).is_equal(["plate_armor"])
	assert_array(Array(upgrades.owned_by(RIVAL))).is_empty()

	# A footman produced afterwards gets what the team owns in one call.
	assert_str(upgrades.add_entity(LATE_FOOTMAN, TEAM, "footman")).is_empty()
	assert_float(_armor_of(LATE_FOOTMAN)).is_equal(2.0)
	assert_int(_gold()).is_equal(40)


func test_cancelling_the_research_in_the_queue_applies_and_charges_nothing() -> void:
	assert_str(upgrades.define(_plate_armor())).is_empty()
	assert_str(upgrades.add_entity(FOOTMAN, TEAM, "footman")).is_empty()
	var production := _make_building()
	var cancelled: Array = []
	production.item_cancelled.connect(func(key: StringName, refund: int) -> void: cancelled.append([key, refund]))
	var spawned: Array = []
	production.production_cancelled.connect(func(scene: PackedScene, _r: int) -> void: spawned.append(scene))

	assert_bool(production.request_item(&"plate_armor", RESEARCH_TIME)).is_true()
	_run(production, RESEARCH_TIME * 0.5)
	assert_int(production.cancel(0)).is_equal(0)
	_run(production, RESEARCH_TIME * 2.0)

	assert_array(cancelled).is_equal([[&"plate_armor", 0]])
	assert_array(spawned).is_empty()
	assert_bool(production.is_empty()).is_true()
	assert_array(log).is_empty()
	assert_bool(upgrades.is_owned(TEAM, "plate_armor")).is_false()
	assert_int(_gold()).is_equal(100)
	assert_float(_armor_of(FOOTMAN)).is_equal(0.0)


func test_asking_twice_in_the_same_step_accepts_only_one() -> void:
	assert_str(upgrades.define(_plate_armor())).is_empty()
	assert_str(upgrades.add_entity(FOOTMAN, TEAM, "footman")).is_empty()
	upgrades.submit(TEAM, "plate_armor")
	upgrades.submit(TEAM, "plate_armor")
	assert_int(upgrades.staged_count()).is_equal(2)

	var results := _step()

	assert_array(results.map(func(r: Dictionary) -> String: return r["status"])).is_equal(["applied", "already_applied"])
	assert_array(log).is_equal([["applied", TEAM, "plate_armor", 1], ["refused", TEAM, "plate_armor", "already_applied"]])
	assert_int(_gold()).is_equal(40)  # paid once
	assert_float(_armor_of(FOOTMAN)).is_equal(2.0)
	assert_int(upgrades.staged_count()).is_equal(0)


func test_two_buildings_finishing_the_same_research_in_one_step_pay_once() -> void:
	assert_str(upgrades.define(_plate_armor())).is_empty()
	var first := _make_building()
	var second := _make_building()
	assert_bool(first.request_item(&"plate_armor", RESEARCH_TIME)).is_true()
	assert_bool(second.request_item(&"plate_armor", RESEARCH_TIME)).is_true()
	for i in ceili(RESEARCH_TIME * 30.0) + 1:
		first.advance(1.0 / 30.0)
		second.advance(1.0 / 30.0)
		_step()
	assert_array(log).is_equal([["applied", TEAM, "plate_armor", 1], ["refused", TEAM, "plate_armor", "already_applied"]])
	assert_int(_gold()).is_equal(40)


func test_an_upgrade_from_upgrade_data_repeats_up_to_its_cap_and_is_revoked() -> void:
	var data := UpgradeData.new()
	data.Id = "drills"
	data.Cost = {"gold": 10}
	data.Modifiers = [{"attribute": "armor", "op": OP_ADD, "value": 1.0}] as Array[Dictionary]
	data.Repeat = "repeatable"
	data.MaxApplications = 2
	data.Revocable = true
	assert_str(upgrades.define(data)).is_empty()
	assert_bool(upgrades.has_upgrade("drills")).is_true()
	assert_str(upgrades.add_entity(ARCHER, TEAM, "archer")).is_empty()
	for i in 3:
		upgrades.submit(TEAM, "drills")
	_step()
	assert_array(log).is_equal([["applied", TEAM, "drills", 1], ["applied", TEAM, "drills", 2],
		["refused", TEAM, "drills", "cap_reached"]])
	assert_float(_armor_of(ARCHER)).is_equal(2.0)
	assert_int(upgrades.application_count(TEAM, "drills")).is_equal(2)
	# A later unit gets both applications.
	assert_str(upgrades.add_entity(FOOTMAN, TEAM, "footman")).is_empty()
	assert_float(_armor_of(FOOTMAN)).is_equal(2.0)

	log.clear()
	upgrades.submit_revoke(TEAM, "drills")
	_step()
	assert_array(log).is_equal([["revoked", TEAM, "drills", 0]])
	assert_float(_armor_of(ARCHER)).is_equal(0.0)
	assert_float(_armor_of(FOOTMAN)).is_equal(0.0)
	assert_int(_gold()).is_equal(80)  # revoking never refunds


func test_research_without_units_lands_on_the_first_unit_later() -> void:
	assert_str(upgrades.define(_plate_armor())).is_empty()
	upgrades.submit(TEAM, "plate_armor")
	_step()
	assert_array(log).is_equal([["applied", TEAM, "plate_armor", 1]])
	assert_str(upgrades.add_entity(FOOTMAN, TEAM, "footman")).is_empty()
	assert_float(_armor_of(FOOTMAN)).is_equal(2.0)


func test_refusals_change_nothing() -> void:
	assert_str(upgrades.define(_plate_armor())).is_empty()
	assert_str(upgrades.define({"id": "siege", "cost": {"gold": 500}, "exclusive_group": "doctrine"})).is_empty()
	assert_str(upgrades.define({"id": "guard", "exclusive_group": "doctrine"})).is_empty()
	assert_str(upgrades.add_entity(FOOTMAN, TEAM, "footman")).is_empty()
	upgrades.submit(TEAM, "siege")
	upgrades.submit(TEAM, "nope")
	upgrades.submit(TEAM, "guard")
	upgrades.submit(TEAM, "siege")
	upgrades.submit_revoke(TEAM, "plate_armor")
	upgrades.submit(TEAM, "plate_armor")
	upgrades.submit_revoke(TEAM, "plate_armor")
	_step()
	assert_array(log.map(func(e: Array) -> String: return "%s:%s:%s" % [e[0], e[2], e[3]])).is_equal([
		"refused:siege:unaffordable", "refused:nope:unknown_upgrade", "applied:guard:1",
		"refused:siege:exclusive_group_conflict", "refused:plate_armor:not_applied", "applied:plate_armor:1",
		"refused:plate_armor:not_revocable"])
	assert_int(_gold()).is_equal(40)
	assert_float(_armor_of(FOOTMAN)).is_equal(2.0)


func test_requirements_are_checked_with_the_teams_context() -> void:
	var requirements := RequirementModule.new()
	assert_bool(requirements.define("has_forge", {"type": "flag_set", "key": "forge"})).is_true()
	assert_str(upgrades.use_requirements(requirements)).is_empty()
	var gated := _plate_armor()
	gated["requirement"] = "has_forge"
	assert_str(upgrades.define(gated)).is_empty()
	upgrades.set_requirement_context(TEAM, {"flags": ["forge"]})
	upgrades.set_requirement_context(RIVAL, {"flags": []})
	upgrades.submit(RIVAL, "plate_armor")
	upgrades.submit(TEAM, "plate_armor")
	upgrades.submit(2, "plate_armor")  # no context: fails closed
	_step()
	assert_array(log).is_equal([["refused", RIVAL, "plate_armor", "prerequisite_failed"], ["applied", TEAM, "plate_armor", 1],
		["refused", 2, "plate_armor", "prerequisite_failed"]])
	assert_int(_gold(RIVAL)).is_equal(100)
	# The context is read at each step: once the rival has its forge, it may research.
	log.clear()
	upgrades.set_requirement_context(RIVAL, {"flags": ["forge"]})
	upgrades.submit(RIVAL, "plate_armor")
	_step()
	assert_array(log).is_equal([["applied", RIVAL, "plate_armor", 1]])


func test_definitions_are_checked_and_setup_is_closed_after_the_first_step() -> void:
	assert_str(upgrades.define({"cost": {"gold": 1}})).contains("needs an id")
	assert_str(upgrades.define({"id": "x", "modifiers": [{"attribute": "speed", "op": 0, "value": 1.0}]})).contains("unknown attribute")
	assert_str(upgrades.define({"id": "x", "cost": {"gold": -1}})).contains("positive")
	assert_str(upgrades.define({"id": "x", "repeat": "always"})).contains("repeat")
	assert_str(upgrades.define({"id": "x", "costs": {}})).contains("unknown key")
	assert_str(upgrades.define({"id": "x", "requirement": "r"})).contains("use_requirements")
	assert_str(upgrades.define(42)).contains("UpgradeData or a Dictionary")
	assert_bool(upgrades.has_upgrade("x")).is_false()
	assert_str(upgrades.define(_plate_armor())).is_empty()
	assert_str(upgrades.define(_plate_armor())).contains("already defined")
	assert_str(upgrades.add_entity(FOOTMAN, TEAM, "footman")).is_empty()
	assert_str(upgrades.add_entity(FOOTMAN, TEAM, "footman")).contains("already added")
	assert_str(upgrades.add_entity(EntityId.INVALID, TEAM, "footman")).is_not_empty()

	upgrades.submit(TEAM, "plate_armor")
	_step()
	assert_str(upgrades.define({"id": "late"})).contains("after the first step")
	assert_str(upgrades.configure(attributes, economy)).contains("after the first step")
	# A removed unit is skipped by later upgrades; the module forgets it.
	assert_bool(upgrades.remove_entity(FOOTMAN)).is_true()
	assert_bool(upgrades.remove_entity(FOOTMAN)).is_false()
	assert_bool(upgrades.has_entity(FOOTMAN)).is_false()


func test_an_unconfigured_module_refuses_requests() -> void:
	var bare := UpgradeModule.new()
	assert_str(bare.define(_plate_armor())).contains("configure")
	bare.submit(TEAM, "plate_armor")
	var results := bare.step(1)
	assert_str(results[0]["status"]).is_equal("not_configured")


func test_the_first_step_closes_setup_even_with_nothing_staged() -> void:
	assert_array(_step()).is_empty()
	assert_str(upgrades.configure(attributes, economy)).contains("after the first step")
	assert_str(upgrades.define(_plate_armor())).contains("after the first step")
	assert_str(upgrades.use_requirements(RequirementModule.new())).contains("after the first step")


## #480: pay on queue. The building charges the team stock when it queues the research, refunds it on cancel,
## and hands it over as paid; submit_paid applies it without charging again and refunds a refused one.
const PLATE_COST := {"gold": 60}


func _make_paying_building() -> ProductionComponent:
	var host: Building = auto_free(Building.new())
	var production := ProductionComponent.new()
	production.auto_step = false
	production.cancel_refund_fraction = 1.0
	host.add_child(production)
	production.owner = host
	add_child(host)
	production.use_economy(economy, economy.stock_of_team(TEAM))
	production.item_completed.connect(func(key: StringName, paid: Dictionary) -> void:
		upgrades.submit_paid(TEAM, String(key), paid))
	return production


func test_research_paid_when_queued_is_owned_after_the_stock_is_spent() -> void:
	assert_str(upgrades.define(_plate_armor())).is_empty()
	assert_str(upgrades.add_entity(FOOTMAN, TEAM, "footman")).is_empty()
	var production := _make_paying_building()

	assert_bool(production.request_item(&"plate_armor", RESEARCH_TIME, 0, 0, PLATE_COST)).is_true()
	assert_int(_gold()).is_equal(40)  # charged when queued
	economy.withdraw(economy.stock_of_team(TEAM), "gold", 40)
	assert_int(_gold()).is_equal(0)
	_run(production, RESEARCH_TIME + 0.1)

	assert_array(log).is_equal([["applied", TEAM, "plate_armor", 1]])
	assert_bool(upgrades.is_owned(TEAM, "plate_armor")).is_true()
	assert_float(_armor_of(FOOTMAN)).is_equal(2.0)
	assert_int(_gold()).is_equal(0)  # not charged a second time


func test_research_paid_when_queued_is_refunded_on_cancel() -> void:
	assert_str(upgrades.define(_plate_armor())).is_empty()
	var production := _make_paying_building()

	assert_bool(production.request_item(&"plate_armor", RESEARCH_TIME, 0, 0, PLATE_COST)).is_true()
	assert_int(_gold()).is_equal(40)
	_run(production, RESEARCH_TIME * 0.5)
	assert_int(production.cancel(0)).is_equal(0)  # the component refunded the stock itself
	_run(production, RESEARCH_TIME * 2.0)

	assert_int(_gold()).is_equal(100)
	assert_array(log).is_empty()
	assert_bool(upgrades.is_owned(TEAM, "plate_armor")).is_false()


func test_two_buildings_finishing_a_paid_research_own_it_once_and_refund_the_second() -> void:
	assert_str(upgrades.define(_plate_armor())).is_empty()
	assert_str(upgrades.add_entity(FOOTMAN, TEAM, "footman")).is_empty()
	economy.deposit(economy.stock_of_team(TEAM), "gold", 20)
	var first := _make_paying_building()
	var second := _make_paying_building()
	assert_bool(first.request_item(&"plate_armor", RESEARCH_TIME, 0, 0, PLATE_COST)).is_true()
	assert_bool(second.request_item(&"plate_armor", RESEARCH_TIME, 0, 0, PLATE_COST)).is_true()
	assert_int(_gold()).is_equal(0)
	var gold_at_refusal: Array = []
	upgrades.upgrade_refused.connect(func(_team: int, _id: String, _status: String) -> void: gold_at_refusal.append(_gold()))
	for i in ceili(RESEARCH_TIME * 30.0) + 1:
		first.advance(1.0 / 30.0)
		second.advance(1.0 / 30.0)
		_step()

	assert_array(log).is_equal([["applied", TEAM, "plate_armor", 1], ["refused", TEAM, "plate_armor", "already_applied"]])
	assert_float(_armor_of(FOOTMAN)).is_equal(2.0)
	assert_int(_gold()).is_equal(60)  # the second charge came back
	assert_array(gold_at_refusal).is_equal([60])  # before the refusal signal


func test_a_paid_submission_skips_the_cost_and_a_refused_one_is_refunded() -> void:
	assert_str(upgrades.define(_plate_armor())).is_empty()
	upgrades.submit_paid(TEAM, "plate_armor", {"gold": 60})
	upgrades.submit_paid(TEAM, "nope", {"gold": 15})
	upgrades.submit_paid(TEAM, "plate_armor", {"gold": 60})
	var results := _step()
	assert_array(results.map(func(r: Dictionary) -> String: return r["status"])).is_equal(["applied", "unknown_upgrade", "already_applied"])
	assert_int(_gold()).is_equal(175)  # nothing charged; 15 and 60 given back
	assert_int(_gold(RIVAL)).is_equal(100)
