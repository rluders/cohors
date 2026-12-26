# Movement domains

Technical feature scenes for movement domains (M11-01) and the rows of the game test matrix Cohors can
answer (#346). They are not a game. Open them from the launcher (`demo/launcher.tscn`) or directly.

| Scene | Shows |
|---|---|
| `movement_domains_2d.tscn` | a tank (ground), a boat (water) and an aircraft (air) on a 40×30 map with a ridge, a lake, a structure, a shore and a landing pad, moved by one `MovementSystem` routed through a `DomainNavigation` |
| `movement_domains_3d.tscn` | the same with `UnitEntity` on the (x, z) plane; the aircraft flies at 8 m, above the ridge (3 m) and the structure (4 m) |

Each domain has its own grid backend (C-07): ground is blocked over the lake, the ridge and the
structure, water is blocked over land, air is open. Units pick their domain with
`navigation_profile.domain`. Their paths and their walkability clamp come from that domain's backend
only, so the tank goes around the ridge and stops at the shore, the boat never leaves the lake, and the
aircraft flies straight over everything. Units of different domains do not separate from each other.
The shore (ground ↔ water) and the landing pad (ground ↔ air) are `DomainConnector`s: the only places a
route may change domain.

A `LineOfFireBridge` (M8-08) holds the ridge and structure tops, and every unit carries a direct-fire
`AttackComponent` (`requires_line_of_fire`, #351) bound to it. The label shows whether each weapon may
fire ("ok") or why not (`line_of_fire_blocked`). In 3D the shot runs between the units' heights, so the
aircraft's altitude counts: the ridge blocks the tank and the boat from each other, not either of them
from the aircraft overhead. 2D has no height axis: each weapon fires on its own plane height
(`line_of_fire_plane_height`), 0.5 for the tank and the boat and 8.5 for the aircraft, so the aircraft
fires over the ridge while the tank cannot fire over it at the aircraft.

**Controls:**
- Left click moves every unit to the point, inside its own domain; the label lists which units
  arrived and which failed (`unreachable`).
- The line is the tank's cheapest route to the point (`DomainNavigation.find_route`): on the lake it
  runs to the shore on ground (orange) and continues on water (blue).

The scene is built in code by `movement_domains_demo.gd`. Tests: `tests/gdscript/test_domains_matrix.gd`
and `tests/csharp/DomainCombatTest.cs`. See `docs/navigation.md` ("Movement domains: game test matrix"
lists the rows and the missing contracts) and `docs/movement.md`.

`domains_map.tres` is the map as a `MapDefinition` (#404) with the ground, water and air grids the demo
builds, a land start west and east of the lake, and a crystal spawn by each. Validation checks that the
starts reach each other around the ridge and the lake on the ground grid and over everything on the air
grid; the water grid has no start on it, so it is not paired.
