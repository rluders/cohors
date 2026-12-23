# Simulation world (C-12, M4-01)

`SimulationWorld` (`addons/cohors/dotnet/Simulation/World/`) is the facade of the simulation: it creates
units, accepts batched commands, advances one fixed tick per `Step()`, and exposes a snapshot. It is
plain C#: no Godot types, no SceneTree, no clock (a test checks the type signatures and sources).

## Time

The world only sees the fixed step (`StepSeconds`, 1/30 s). Frame time lives outside it:
`FixedStepAccumulator` turns frame deltas into whole steps, and the `SimulationDriver` Node
(`Simulation/Hosting/`) is the only code that reads `_Process(delta)`.

Spiral-of-death guard: at most `MaxCatchUpSteps` (default 5) steps run per frame. When more are owed,
the excess time is dropped, not carried over, so a slow step cannot make the next frame owe more. The
drop is reported: `LastDroppedSteps`, `TotalDroppedSteps`, and the driver's `stepped(tick, steps_run,
dropped_steps)` signal. The simulation then runs slower than real time instead of freezing the frame.

## Pipeline

One `Step()` runs five stages in order, each timed (`LastTimings`, `TotalTimings`):

1. **Commands**: batches submitted since the last step are applied in submission order. A command
   submitted at any other time waits for the next step, so latency is at most one tick and nothing
   changes mid-step. Unknown, stale, or non-finite commands are counted in `RejectedCommands`.
2. **Navigation intent**: each new move order becomes a path. With a `NavigationWorld` injected through
   `SimulationConfig.Navigation` (C-06), the C# grid pathfinder is used; otherwise the path is a straight line. A move order with no path is counted in `UnroutableCommands`.
3. **Steering**: path cursor and desired velocity per unit through `SteeringPipeline` (C-09).
4. **Movement**: `MovementIntegrator` advances velocity and position. With navigation injected, each step is clamped to walkable ground
   with the `clamp_moves` rule (straight step, else slide along x, else along y, else stay), so
   separation cannot push a unit into a blocked cell. Then the height (#350, below).
5. **Post-step**: arrival clean-up, the snapshot arrays, the tick counter.

Units are processed in creation order. Combat and vision stages plug in after steering later.

## Height (#350)

Positions are on the simulation plane; each unit also has a height, its elevation above the plane (3D y).
`CreateUnits(positions, profiles)` gives each unit a `SimUnitProfile`: a `SimDomain` (ground 0, water 1,
air 2, the target-layer ids) and, for air, an `Altitude`. `CreateUnits(positions)` makes ground units. A
batch with a profile count other than zero or one per position, a non-finite altitude or an unknown domain
is rejected whole.

- **Ground and water** units take the elevation of the `SimulationConfig.Navigation` cell under them after
  every movement step (0 without a grid or outside it). A water world's grid elevation is its water surface.
- **Air** units keep their altitude for life: a constant band, whatever the ground below. The world still
  has one navigation grid: an air world is given the air grid (or none), as `DomainNavigation` does per domain.

`TryGetHeight(id)`, `GetSnapshot().Heights` and the state hash (`ComputeStateHash`) include it, so
`SimulationReplay.Run(config, units, profiles, log, ticks)` reproduces heights tick by tick.

## Interim choices

Storage is plain arrays and neighbours are found by brute force; M4-02 replaces both with SoA storage and a
spatial index. `GetSnapshot()` returns a temporary read-only view of the world arrays, valid until the
next step; M4-03 replaces it with the double-buffered snapshot.

## GDScript

`SimulationFacade` (`addons/cohors/features/simulation/simulation_facade.gd`) wraps a `SimulationDriver`:
`create_units(PackedVector2Array, domain = &"ground", altitude = 0.0) -> PackedInt64Array` (`&"air"` flies at
`altitude`, `&"water"` and anything else follow the surface), `submit_moves(ids, targets)`, `submit_stops(ids)`,
`get_snapshot()` (a handle with `get_ids/get_positions/get_velocities/get_heights/get_tick`, copied packed
arrays). 3D callers pass (x, z) as `Vector2`.

## Selection and commands by ID (M4-06)

The world owns a spatial hash (`SimulationWorld.SpatialIndex`, C-10) rebuilt once per step in one batch
(`SetPositions`). Selection and commands read it; neither scans Nodes or holds movement state.

- **Selection.** `SelectionManager.simulation` set: a click asks `query_circle` around the ground point under
  the cursor (`click_radius`), a box projects its four corners onto the ground plane and asks `query_rect` for
  that area, then keeps the units whose position, projected back to the screen, is inside the box. The query
  cap is `SimulationConfig.MaxQueryResults` (16,384); a box that exceeds it returns the nearest units and
  `was_last_query_truncated()` is true. A box corner above the horizon is skipped, so such a box only covers the
  part of the ground it reaches. Selection events are unchanged (E-02): one `ENTITY_SELECTED` per unit that
  joins, one `SELECTION_CHANGED`; they scale with the change, not with the crowd.
- **Commands.** `SimCommand` carries `Recipients` (an `EntityId[]`). A selection-wide order is one command with
  every selected ID; a per-slot formation order is one command per slot with one recipient. `CommandManager`
  validates against `EntityRegistryView`, which also answers for simulated units (`is_simulated`,
  `prefetch`, `simulated_positions`: one call per recipient list), then sends everything one dispatch accepts
  through `SimulationFacade.submit_move_orders(ids, offsets, targets, policies, kinds)`: one call, one row per command
  (`policies` holds the queue policy of each row, `kinds` its order kind: Move, AttackMove or Hold, see [orders.md](orders.md)). Each
  recipient is checked when the world applies the command; a stale ID is counted in `RejectedCommands` and
  skipped, the others still apply. `ORDER_ISSUED` / `ORDER_FAILED` are emitted as before (E-03).
- **Special Node entities** keep the registry and `_on_command_issued`. They share the command path: the same
  command can hold Node IDs and simulated IDs. To keep the two ID spaces apart, simulated indices start at
  `SimulationDriver.FirstIndex` (0x10000000), above anything the registry hands out.
- **Limits.** Simulated units belong to the issuing manager's team (the world stores no team). Only MOVE reaches
  simulated units; ATTACK and FOLLOW wait for M6. Neighbour search inside the step is still brute force.
