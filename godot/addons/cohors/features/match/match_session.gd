class_name MatchSession
extends RefCounted
## One match from start to end (#417): the MatchSetup it started from, what MatchLoader built, and how
## it ended. Make one from a successful load: MatchSession.new(setup, loader.load_match(setup, world)).
## The host calls commit(tick) once per simulation tick instead of MatchRulesBridge.commit, or calls
## check() after committing the rules itself; either emits `match_ended` once, on the first call that
## finds MatchRulesBridge.is_ended().

## The match is over. `result` is end_result: `winners` (ascending teams), `alliance` (-1 for a draw),
## `draw`, `defeated` (the setup's defeated teams, ascending), `tick` (-1 when check() was given none),
## `local_team` and `outcome`, the local team's "victory", "defeat" or "draw" ("" without a local team).
signal match_ended(result: Dictionary)

var setup: MatchSetup
var load_result: MatchLoadResult
## True once match_ended has been emitted.
var ended := false
## The payload of match_ended; empty while the match runs.
var end_result: Dictionary = {}


func _init(match_setup: MatchSetup, loaded: MatchLoadResult) -> void:
	setup = match_setup
	load_result = loaded


## Commits the match rules for `tick` (MatchRulesBridge.commit), then check(tick). True when the match
## has ended.
func commit(tick: int) -> bool:
	if not ended:
		load_result.rules.commit(tick)
	return check(tick)


## Emits match_ended the first time the rules report the match ended. True when it has ended.
func check(tick := -1) -> bool:
	if ended:
		return true
	var rules := load_result.rules
	if not rules.is_ended():
		return false
	ended = true
	var defeated := PackedInt32Array()
	for slot in setup.slots:
		if rules.is_defeated(slot.team):
			defeated.append(slot.team)
	defeated.sort()
	var winners := PackedInt32Array(rules.get_winners())
	var draw: bool = rules.is_draw()
	var local_team := load_result.local_team
	var outcome := ""
	if local_team >= 0:
		outcome = "draw" if draw else ("victory" if winners.has(local_team) else "defeat")
	end_result = {
		"winners": winners,
		"alliance": rules.get_winning_alliance(),
		"draw": draw,
		"defeated": defeated,
		"tick": tick,
		"local_team": local_team,
		"outcome": outcome,
	}
	match_ended.emit(end_result)
	return true
