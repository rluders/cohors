# Debug dock (M7-02)

An editor-only, read-only dock that shows navigation, movement, vision, simulation, snapshot, and entity
state in one place, with overlay toggles and a rolling frame/tick graph. It is not a profiler
replacement and has no remote debugging.

Code: `godot/addons/cohors/editor/debug_dock.gd` (UI), `editor/debug_graph.gd` (graph),
`debug/debug_dock_model.gd` (data and panel logic), registered in `addons/cohors/plugin.gd`. Tests:
`godot/tests/gdscript/test_debug_dock.gd`.

## How it works

- The plugin adds the dock bottom-left of the right dock area and points it at the **edited scene root**.
  The dock finds the nodes it reads by type or method under that root; a missing node gives the panel
  an explicit `No data: …` message instead of an error.
- In the editor, a node whose script is not a tool script (`SimulationFacade`, the C# `SimulationDriver`
  and `GridNavigationBackend`) is a placeholder whose methods do not exist. The dock does not call it:
  `discover()` lists it under `editor_only`, and its panels say `No data: <type> runs only in the game.`
  (#476). `tools/ci/check-editor-scenes.sh` checks this in a headless editor.
- It reads through getters only (`get_tick`, `get_stage_milliseconds`, `get_flow_cache_stats`, …). It never
  steps, commands, or edits the simulation. The one thing it writes is the overlay enable flags.
- Frame times are sampled every frame into a 240-sample ring (cheap); panels and the graph refresh every
  `refresh_interval` seconds (0.25 s) and only while the dock is visible. Tick samples are added only
  when the driver's tick advances.
- Exports exclude `addons/cohors/editor/*` (`godot/export_presets.cfg`), so the dock is absent in games.

## Panels

| Panel | Meaning | Source |
|---|---|---|
| Grid and chunks | Navigation grid revision, size, and what the grid overlay drew last frame | `NavigationGridRuntime`, grid overlays |
| Flow field and path | Pathfinder implementation (managed/native), flow cache entries, bytes, hits/misses, invalidations/evictions, last query | `GridNavigationBackend` |
| Vision visibility | Whatever a vision backend reports from `get_debug_stats()`; the node joins group `cohors_vision_debug` | `VisionOverlay2D/3D` (M5-05) |
| Movement and steering | Registered movers, per-phase step time (µs), simulated units, rejected commands | `MovementSystem`, simulation driver |
| Simulation tick stages | Tick number, last step time per stage (commands, navigation intent, steering, movement, post-step), dropped steps | `SimulationDriver` |
| Snapshot sizes | Units in the snapshot and an estimated packed size (24 bytes per unit: id, position, velocity) | `SimulationDriver` |
| Entity counts | Node entities and simulated units | `EntityRegistry`, `SimulationDriver` |

The summary line shows frame and tick p50/p95, the last sample, and the budget for the current scale
(1k, 2k, 5k, or 10k units, from [performance budgets](../website/content/docs/reference/performance-budgets.mdx)):
`within` when p95 is at or under the budget, `over` otherwise. The graph draws frame (blue) and tick
(orange) with the budget as a red line.

## Overlay toggle

The **Debug overlays** switch turns every `NavigationGridOverlay2D/3D` (M2-11) and every node in group
`cohors_vision_overlay` with an `enabled_at_runtime` property (the M5-05 vision overlay) on or off. It sets
`enabled_in_editor` in the editor and `enabled_at_runtime` otherwise. The switch is disabled when the
scene has no overlay. Note it changes an exported property of the overlay node; do not save the scene
with the switch in the state you do not want.

## Limits

- The dock sees the edited scene, not a separately running game process (no remote debugging).
- The vision panel shows "no data" while the vision overlay is off or has not drawn.
- Tick stage times are zero until the simulation has stepped (the panel says so).
