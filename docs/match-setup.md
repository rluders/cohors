# Match setup: MatchSetup, MatchLoader and MatchSession (#417)

The framework's match bootstrap (#402): the choices a match starts from, the loader that builds the world
from them in a fixed order, and the session that ends with `match_ended`. The screens on top (#419) and the
settings store (#418) are separate slices.

User docs: [Match setup](../website/content/docs/systems/match-setup.mdx). Tests:
`godot/tests/gdscript/test_match_loader.gd` (fixtures in `godot/tests/fixtures/match/`).

## Pieces

| Piece | Where | Role |
|---|---|---|
| `MatchSetup` | `addons/cohors/features/match/match_setup.gd` | `map`, `map_definition` (optional, #404), `slots`, `factions`, `rules`, `seed`, `spawn_radius`; `get_warnings()`, `get_map_start_indices()`, `condition_for(alliance)`, `get_local_team()`. |
| `PlayerSlot` | `addons/cohors/features/match/player_slot.gd` | `team`, `alliance`, `color`, `faction`, `controller` (`LOCAL`, `NONE`, `AI` reserved), `start_index`, `starting_resources`, `starting_units` (`CatalogEntry`). |
| `MatchLoader` | `addons/cohors/features/match/match_loader.gd` | `load_match(setup, parent) -> MatchLoadResult`; optional `economy`, `rules`, `teams`, `selection`, `vision`, `hud_nodes`. |
| `MatchLoadResult` | `addons/cohors/features/match/match_load_result.gd` | `errors`, `map`, `economy`, `rules`, `teams`, `stocks`, `units`, `starts` (world positions), `local_team`. |

Starts come from #404: a `MapDefinition`'s `slots[i].start_position`, or the `slot` of the `StartPosition2D` /
`StartPosition3D` markers (`addons/cohors/features/authoring/`).
| `MatchSession` | `addons/cohors/features/match/match_session.gd` | `setup`, `load_result`, `ended`, `end_result`; `commit(tick)`, `check(tick)`; `match_ended(result)`. |
| `CohorsValidation` | `addons/cohors/editor/cohors_validation.gd` | Reports `MatchSetup.get_warnings()` as errors, in the inspector and `validate_project.gd`. |

## Load order

0. **Check** everything that can be checked before building: the setup's validation, a parent inside a tree
   with an `EntityRegistry`, a configured `TeamContextBridge` when a slot has a faction, and the
   `team` / `observing_team` / `local_team` properties of the local-team targets.
1. **Map.** Instantiate it under the parent and find each slot's start: `map_definition.slots[start_index]`'s
   `start_position` (on the map root's plane) when the setup has a definition, else the marker whose `slot` is
   `start_index`. A missing start, or two markers for one slot, fails here, before any service changes.
2. **Stocks.** `EconomyModule.create_team_stock(team, -1)` per slot, then a deposit per starting resource.
3. **Doctrines.** `TeamContextBridge.stage_grant(team, DOCTRINE_GRANT_KEY, modifiers, capabilities)` per slot
   with a faction, then `commit(0)`; a refused grant fails the load.
4. **Units.** Instantiate each starting entry's scene, set `team`, place it at the start plus its offset, add it
   under the map root. A unit without an `EntityId` fails the load.
5. **Rules.** `MatchRulesBridge.add_team(team, alliance, setup.condition_for(alliance))` per slot, then
   `add_entity(id, team, tags)` per starting unit, tags being the entry id and the unit's groups.
6. **Local team.** The first `LOCAL` slot's team goes to `selection.team`, `vision.observing_team` and each
   `hud_nodes[i].local_team`.

## Decisions

- **`MapDefinition` first, markers second.** With a definition, its slot indices are the starts and the
  scene's markers are not read (`MapDefinition` validation already checks they agree). The definition's own
  per-slot `starting_units` and `starting_resources` are not applied: the `PlayerSlot` is the one source for a
  match, and a setup screen (#419) can copy the map's defaults into it.
- **Starts are checked without instantiating the map.** Without a definition, `get_map_start_indices()` reads
  the scene's saved state with `MapDefinition._collect_markers` (instanced and inherited scenes, later
  overrides win), the same reader `MapDefinition` validation uses, so `CohorsValidation` keeps its rule of
  never instantiating a scene. The loader checks the instantiated map again (two markers for one slot is an
  error there).
- **Seeded layout.** One unit stands on its start; more go evenly around a circle of `spawn_radius` whose
  first angle comes from a `RandomNumberGenerator` seeded with `hash([seed, team])`. Slot order does not move
  a team's units; the layout is world-aligned (the start's facing is not applied).
- **Factions are data in the setup.** `MatchSetup.factions` maps a faction id to the `stage_grant` arguments
  (`modifiers`, `capabilities`). The doctrine is granted under one key (`DOCTRINE_GRANT_KEY`, 1), so a game
  can revoke it. The loader cannot build a `TeamContextBridge` (it needs the game's `AttributeBridge`), so a
  faction without one is a load error.
- **Unlisted alliances use elimination.** `rules` lists conditions per alliance; an alliance it does not list
  is defeated when every registered entity is destroyed (`MatchSetup.DEFAULT_CONDITION`).
- **Services are optional.** The loader creates an `EconomyModule` and a `MatchRulesBridge` when none is set,
  loading them by path (#370). A failed load after step 1 frees the map; services passed in keep the state of
  the earlier steps, so a retry needs fresh ones.
- **Ending.** `MatchSession.commit(tick)` commits the rules then checks; `check()` serves a host that commits
  the rules itself. Either emits `match_ended` once. The session does not drain the rules' events, so other
  listeners still get `team_defeated` and `match_ended` from `drain_events()`.
- **Validation** (errors): a map and slots; null slots; unique, non-negative teams; non-negative alliances; at
  most one `LOCAL` slot; no `AI` slot (reserved); a start the map has and no slot shares; a known faction;
  non-negative starting amounts with a type; starting units that are units or buildings with a scene; faction
  doctrine shapes; rule shapes `add_team` accepts.
- **Color** is data for the HUD and minimap; the loader does not apply it.
