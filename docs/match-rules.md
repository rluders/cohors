# Match rules and defeat conditions (#345)

`MatchRules` (`godot/addons/cohors/dotnet/Gameplay/MatchRules.cs`) is the match state every skirmish needs:
teams, which entities count, when a team is defeated, and when the match ends. It is plain C# with no Godot
types; `MatchRulesBridge` is the GDScript face. Menus, score screens and what a defeat does to the losing
team's units stay with the game.

## Teams and alliances

`AddTeam(team, alliance, condition)` registers a `TeamId` (the same owner scope as `TeamContext`) in an
alliance, any non-negative number. Teams that share an alliance win together. Each team has exactly one
`IDefeatCondition`. Teams cannot be added after the match ended.

## Entities

`AddEntity(entity, team, tags)` counts an entity for a team, with optional tags (`hq`, `building`...). Only
registered entities count: a game registers what matters to its rules, not every projectile or decoration.
`ReportDestroyed(entity)` stages its death; a second report, or a report of an unknown entity, returns false
and changes nothing.

A downed unit (#455) that does not count (`DownedComponent.counts_while_downed` off) is reported with
`ReportDowned(entity)`: from the next `Commit` it counts as lost (so a team whose last unit goes down is defeated)
until `ReportRescued(entity)` counts it as alive again. Its later `ReportDestroyed` marks it destroyed without
counting it twice. Both are staged like deaths; the last downed or rescued report of an entity in a tick wins.

## Defeat conditions

A condition reads `IMatchForces`: live and lost registered entities of a team, in total and by tag. It must
depend on those counts alone (no clock, no randomness), so a replay repeats it.

| Condition | Defeated when |
|---|---|
| `KeyEntitiesDestroyed(tag)` | the team lost at least one entity with the tag and has none left alive (the headquarters). A team that never had one is never defeated by it. |
| `AllEntitiesDestroyed` | the team lost at least one registered entity and has none left alive (elimination). |

A game that wants "headquarters or everything" writes a small condition that combines both.

## Commit: the tick boundary

`Commit(tick)` applies, in this order:

1. every death staged since the last commit;
2. the condition of each standing team that lost an entity in this commit, in ascending team order (one call
   per team, however many entities it lost); a defeated team records a `TeamDefeated(team, tick)`;
3. if a team was defeated: the match ends when at most one alliance has a standing team, provided at least
   two alliances were registered. `MatchEnded(winners, alliance, tick)` lists every team of the remaining
   alliance in ascending order, allies defeated earlier included.

A commit without staged deaths checks nothing, so conditions run on death events, not every frame. Because
every death of the tick is applied before any check, the last two alliances losing on the same tick end the
match as a **draw**: `Winners` is empty and `Alliance` is `MatchRules.NoAlliance`. The order of the reports
inside one tick never changes the result.

The match ends once. Later commits still apply deaths (the counts stay right) but defeat no one and emit
nothing. Events are buffered in `DefeatedEvents` and `EndedEvents` until `ClearEvents()`; `Result` keeps the
outcome.

## GDScript

`MatchRulesBridge` takes teams as `int`, entities as the packed `EntityId` and tags as a
`PackedStringArray`. Conditions are Dictionaries: `{"type": "key_entity", "tag": "hq"}` or
`{"type": "elimination"}`; anything else makes `add_team` return false. `drain_events()` returns
`team_defeated` (`team`, `tick`) dictionaries, then at most one `match_ended` (`winners`, `alliance`, `draw`,
`tick`). `reset()` starts a new match.

A host forwards `ENTITY_DESTROYED` (E-04) to `report_destroyed` and calls `commit(tick)` once per simulation
tick, after the tick's damage.

## Demo and tests

`demo/combat/` registers blue (alliance 0, elimination) and red (alliance 1, key entity `hq`: the target).
Destroying the target shows "VICTORY"; losing every blue unit shows "DEFEAT". The banner is one centered
label, no menu.

- `godot/tests/csharp/MatchRulesTest.cs`: key entity, elimination, alliances, the same-tick draw, checks only
  on deaths, and repeatable results.
- `godot/tests/gdscript/test_match_rules_bridge.gd`: the bridge's conditions, events and refusals.
- `godot/tests/gdscript/test_combat_demo.gd`: victory and defeat in the demo, 2D and 3D.
