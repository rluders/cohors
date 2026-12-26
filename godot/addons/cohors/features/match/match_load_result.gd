class_name MatchLoadResult
extends RefCounted
## What MatchLoader.load_match() built (#417). On a failed load `errors` says why, `map` is null and
## nothing was added to the tree.

## Why the load failed, in the order found. Empty on success.
var errors := PackedStringArray()
## The instantiated map, a child of the loader's parent.
var map: Node
## The EconomyModule holding the team stocks.
var economy: RefCounted
## The MatchRulesBridge the teams and starting units are registered with.
var rules: RefCounted
## The TeamContextBridge the doctrines were granted in; null when the loader was given none.
var teams: RefCounted
## Team to its stock handle in `economy`.
var stocks: Dictionary[int, int] = {}
## Team to its spawned starting units, in PlayerSlot.starting_units order.
var units: Dictionary[int, Array] = {}
## Team to the world position of its start: a Vector2 on a 2D map, a Vector3 on a 3D map.
var starts: Dictionary[int, Variant] = {}
## The LOCAL slot's team, or -1 when no slot is LOCAL.
var local_team := -1


func is_ok() -> bool:
	return errors.is_empty()
