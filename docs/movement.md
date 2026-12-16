# Movement and steering (C-09)

Navigation answers *where to go* ([navigation.md](navigation.md)). Movement answers *how to get
there*: a fixed pipeline of desired-velocity **stages**, then one separate **integration** step. The
stages are pure functions that you can test without a scene tree. One `MovementSystem` per world
(M3-02) runs the integration step once per tick for every unit, and nothing else moves the unit.

## Layout

| Path | What |
|---|---|
| `addons/cohors/dotnet/Movement/SteeringTypes.cs` | `Vec2`, `TargetMode`, `SteeringNeighbor`, `SteeringObstacle`, `SteeringConfig` |
| `addons/cohors/dotnet/Movement/SteeringStages.cs` | the stages: `Seek`, `Arrive`, `Separation`, `Avoidance` (+ `HasArrived`) |
| `addons/cohors/dotnet/Movement/SteeringPipeline.cs` | `SteeringPipeline` (stage order), `MovementIntegrator`, `PathCursor` |
| `addons/cohors/dotnet/Movement/MovementBackend.cs` | the GDScript-facing node: packed batches in, packed results out |
| `addons/cohors/features/movement/movement_profile.gd` | `MovementProfile`, the configuration as an authorable `Resource` |
| `addons/cohors/features/movement/unit_mover.gd` | `UnitMover`, one unit's order, path cursor, and timers on its simulation plane (M3-02) |
| `addons/cohors/features/movement/movement_system.gd` | `MovementSystem`, the single movement owner of a world (M3-02) |
| `addons/cohors/entities/unit_entity.gd`, `unit_entity_2d.gd` | the 3D and 2D units; both drive a `UnitMover` |
| `tests/csharp/SteeringStagesTest.cs`, `tests/gdscript/test_movement_backend.gd` | stage tests and wrapper tests |
| `tests/gdscript/test_unit_movement.gd` | unit regression tests: arrival, failure, walls, stuck recovery, 2D/3D parity |

The stages use no Godot types (no `Node`, `SceneTree`, physics, or `Vector2`). They take their own
`Vec2` on the ground plane: (x, y) in 2D and (x, z) in 3D. Because of this, the C++ port (M3-05) can
share the formulas. Lengths are world units (pixels in 2D, metres in 3D), speeds are units per
second, and acceleration is units per second squared.

## Stage order

`SteeringPipeline.DesiredVelocity` applies the same order to every agent:

1. **Target.** `Seek` for `TargetMode.Seek`, `Arrive` for `TargetMode.Arrive`, and nothing for
   `None`. The weight is 1.
2. **Separation** over the neighbours, in the order the caller gives them, times
   `separation_weight`.
3. **Avoidance** along the direction of the target stage, or along the current velocity when that
   stage gives zero, times `avoidance_weight`.
4. **Sum** in that order, then cap the length at `max_speed`.

Floating-point sums depend on order, so the order is part of the contract. A port must keep both the
stage order and the neighbour order. No stage relies on hash-map iteration.

## Stages

| Stage | Result |
|---|---|
| Seek | `normalize(target - position) * max_speed`. It is zero on the target and is never NaN. |
| Arrive | Like seek, but inside `arrival_radius` the speed scales by `distance / arrival_radius`. Within `arrival_tolerance` the result is zero. |
| Separation | The sum, over neighbours closer than `separation_radius`, of `away_unit * (1 - distance / radius)`, times `max_speed`. Two coincident agents push along ±x: the smaller key goes to -x and the larger to +x, so the pair stays symmetric. An agent that appears in its own neighbour list is ignored. |
| Avoidance | It finds the nearest circle obstacle in the corridor ahead. The corridor runs `avoidance_lookahead` plus the combined radius along the heading. Its half-width is `agent_radius + obstacle radius`. The stage returns a perpendicular side-step away from the side that the obstacle centre is on. For an obstacle dead ahead, the side-step is the counter-clockwise perpendicular `(-h.y, h.x)`. The magnitude is `max_speed * (1 - ahead / reach)`. When two obstacles are at the same distance, the first in input order wins. **Overlap comes first:** if the agent already overlaps an obstacle (centre distance below the combined radius), the result is a push-out at `max_speed` along `position - centre`, from the deepest overlap. This holds even when the centre is behind the agent or the agent has no heading. An agent exactly on a centre is pushed along `(-h.y, h.x)`, or along +x when it has no heading. |

Vectors at or below `Vec2.Epsilon` (1e-6) count as zero length. Normalizing them gives zero, so no
stage divides by zero.

## Integration

`MovementIntegrator.Step(position, velocity, facing, desired, config, delta)` limits the velocity
change to `max_acceleration * delta`, caps the speed at `max_speed`, and then advances the position
by `velocity * delta`. The facing is the unit velocity. While the agent is stopped, the facing keeps
its previous value. A `delta` at or below zero changes nothing. This is the integration step that
C-09 defines. It runs in the `MovementSystem` (below).

`PathCursor.Advance` moves a cursor past the intermediate path points that are within
`waypoint_tolerance`. It goes through the points in order and never moves past the last point.
`PathCursor.ModeAt` gives `Seek` before the last point and `Arrive` on the last point.

## `MovementProfile`

Use `max_speed`, `max_acceleration`, `arrival_radius`, `arrival_tolerance`, `waypoint_tolerance`,
`agent_radius`, `separation_radius`, `separation_weight`, `avoidance_lookahead`, and
`avoidance_weight`. The defaults are at 3D scale, so scale them for a 2D profile. The "Entity timers"
group (`stuck_window_ticks`, `stuck_speed_fraction`, `stuck_side_ticks`, `facing_smoothing_ticks`,
`rest_speed`) configures the `UnitMover`, not the C# stages. `get_warnings()`
lists impossible values, and `is_valid()` is true when there are none. A NaN or infinite value is
reported as not finite, and `prepare()` rejects it, so it never reaches the stages.

## `MovementBackend` (GDScript)

Load the backend by path, as with navigation backends. Then bind a profile:

```gdscript
var movement: Node = load("res://addons/cohors/dotnet/Movement/MovementBackend.cs").new()
movement.prepare(profile)  # false for a null or invalid profile; call again after editing it
```

| Method | Returns |
|---|---|
| `compute_desired_velocities_2d(positions, velocities, targets, modes, neighbor_offsets, neighbor_indices, obstacles)` | `PackedVector2Array`, one desired velocity per agent |
| `compute_desired_velocities_3d(...)` | the same with `PackedVector3Array` on (x, z); the output y is 0 |
| `integrate_2d(positions, velocities, desired, facings, delta)` / `integrate_3d(...)` | `[positions, velocities, facings]`; in 3D the positions keep their y |
| `neighbor_lists_2d(positions, radius)` | `[neighbor_offsets, neighbor_indices]`: every other agent closer than `radius`, ascending index; works unprepared (M3-02 interim until the spatial hash, M3-03) |

The packed layout has one entry per agent in every per-agent array:

- `modes` (`PackedByteArray`): 0 none, 1 seek, 2 arrive.
- `neighbor_offsets` (`PackedInt32Array`, agents + 1 entries) and `neighbor_indices` hold the
  neighbours in compressed-row form. Agent `i` has the neighbours
  `neighbor_indices[offsets[i] .. offsets[i + 1]]`, and these are indices into the same batch. When
  both arrays are empty, no agent has neighbours. The agent index is the separation tie-break key.
  M3-03 supplies these lists from the spatial hash. Until then, the caller builds them.
- `obstacles` (`PackedFloat32Array`) holds circles that the whole batch shares, as `x, y, radius`
  triples (`x, z, radius` in 3D).

An unprepared backend returns an empty array. Malformed input also returns an empty array, and it
pushes an error. Malformed input means mismatched sizes, bad offsets, an index outside the batch, or
an obstacle array whose size is not a multiple of 3. The backend never computes part of a batch. One
call handles the whole batch, in agent index order, so the results are deterministic for identical
input.

## Units and the movement system (M3-02)

```mermaid
flowchart LR
  Order["unit.move(target)"] --> Pending[UnitMover: pending]
  Pending -->|"find_paths batch (C-07)"| Path[path on the sim plane]
  Path --> Cursor[path cursor: seek / arrive]
  Cursor -->|"one batch per profile"| Stages["MovementBackend: stages (C-09)"]
  Stages --> Timers[stuck side-step override]
  Timers --> Integrate["integrate_2d (one owner)"]
  Integrate --> Adapter["SpatialAdapter apply_transform (C-03)"]
  Adapter --> Signals["movement_finished / movement_failed / passive_*"]
```

Add one `MovementSystem` node to the world. Set its `navigation_backend` to a C-07 backend. When it
also has a `navigation_profile`, the system prepares that backend at ready on the world's 2D or 3D
navigation map. `UnitEntity` (3D) and `UnitEntity2D` (2D) find the system through its group, as they
find the `EntityRegistry`. Each unit registers a `UnitMover` that wraps its spatial adapter, so every
step below works on the simulation plane, (x, y) in 2D and (x, z) in 3D. 2D and 3D units run the same
code, and a test checks that their trajectories match.

Once per physics tick (`step(delta)`; turn `auto_step` off to drive it yourself), the system:

1. Answers pending orders with one `find_paths` call. It sends at most the backend profile's
   `query_budget` queries per tick, and the rest wait. An empty path fails the order with
   `unreachable`. A missing backend, or a backend of the other dimension, fails it with
   `no_navigation`.
2. Groups the units by `MovementProfile`. Each group makes one call to each of `neighbor_lists_2d`,
   `compute_desired_velocities_2d`, and `integrate_2d` on a `MovementBackend` bound to that profile.
   Units without a profile share `MovementProfile.shared_default()`, so they batch together. The system
   reads an edited profile again on its next tick.
3. Keeps every step on walkable ground with one `clamp_moves` call (C-07) on the navigation backend,
   whatever moved the unit: its path, separation, a stuck side-step, or a passive push. A step into
   blocked ground slides along x or along y (z in 3D), or stops. The unit's velocity becomes the step
   it really made, so a unit held against a wall reads as stuck. A unit that is already on blocked
   ground (a wall was added under it) may step out of it.
4. Writes the result through each unit's adapter. A unit that stands still is not written to.
5. Emits the unit signals after the whole batch is applied.

### Walls are navigation data, not colliders

Movement does not use physics collision. The prototype `Soldier` moved with `move_and_slide`, so any
collider stopped it. Now the only obstacles a unit respects are the ones in the navigation backend's
data:

- the grid backend's blocked cells, including runtime obstacles (`NavigationGridRuntime`);
- the navmesh backends' map: anything outside the navigation mesh or polygon.

A collider that is not in the navigation data does not stop units. Units also don't collide with
each other physically: separation keeps them apart. To block movement, bake the obstacle into the
navmesh, block its grid cells, or carve it at runtime. A `StaticBody3D` on its own is not enough. The
circle `obstacles` on the `MovementSystem` steer units around (the avoidance stage), but they don't
clamp positions.

Precision: the grid backend checks the exact cell of each sampled point. The navmesh backends answer
through `NavmeshWalkabilityCache`, which queries the map's closest point once per square of a quarter
of min(`cell_size`, `agent_radius`) and per map iteration. A unit can therefore end up a fraction of
that square past a navmesh edge. That is well inside the agent-radius margin a baked navmesh leaves
around obstacles. A step is sampled every half `cell_size` of the navigation profile.

The `UnitMover` keeps the order, the path cursor, and three timers:

| Concern | Behaviour |
|---|---|
| Path cursor | `PathCursor` semantics: it skips intermediate points within `waypoint_tolerance`, seeks them, and arrives at the last point. |
| Arrival | `movement_finished` fires once, within `arrival_tolerance` of the goal. It also fires for a unit that is stuck anywhere inside `arrival_radius` of the goal (up to 2 m away with the default profile; see stuck prevention), so check the distance when gameplay needs the exact point. The unit then stands still (its velocity is zero). |
| Failure | `movement_failed(reason)` fires instead, and the unit stays where it is. `reason` is one of `unreachable`, `no_navigation`, `no_movement_system`, `invalid_target`, or `invalid_profile`. |
| New order, `stop()` | The current order ends with no signal. `stop()` also stands the unit still. |
| Stuck prevention | Over `stuck_window_ticks`, the mover compares the actual speed with the speed that the target stage asked for (`max_speed` while seeking, less while arriving). Below `stuck_speed_fraction`, the unit side-steps at `max_speed` for `stuck_side_ticks` ticks. It steps perpendicular to its waypoint, on the side away from the previous point. If the unit is already nearer the next point than its waypoint is, it skips the waypoint instead, because the waypoint lies inside an obstacle the path does not know about. Inside `arrival_radius` of the goal, a stuck unit finishes, because other units crowd the goal. |
| Facing smoothing | The facing is the mean of the last `facing_smoothing_ticks` movement directions faster than `rest_speed`. The window resets when something else moves the unit. |
| Passive movement | `passive_movement_started` fires when a unit without an order moves faster than `rest_speed`, for example when separation pushes it. `passive_movement_finished` fires when it slows down again. |

These timers replace the prototype's frame-window stuck prevention and rotation low-pass filter. They
behave the same way and use the same defaults (10, 0.3, 15, 10). The prototype's exported
`UPPER_CASE` tuning values, `speed`, `INITIAL_DISPERSION_FACTOR`, and
`PASSIVE_MOVEMENT_TRACKING_ENABLED` are gone (ADR-027). Separation now spreads out stacked units, and
the passive signals are always on.

The demo `Soldier` uses `demo/common/scenes/entities/units/soldier_movement.tres`. Its `max_speed` is
1.6667 m/s, which is the prototype's effective speed (`speed = 100` per physics frame at 60 Hz, fed
to `move_and_slide` as a velocity). Its `waypoint_tolerance` is 1.0, the agent's `path_desired_distance`.
The prototype finished within the agent's `target_desired_distance` of 1 m. The new profile arrives
within 0.1 m and slows down inside 0.5 m. Units keep the height they spawn at, and are no longer
snapped onto the navmesh height at spawn.

### One movement owner (M3-08)

The `MovementSystem` is the only thing that moves a unit: it reads the speed from the unit's
`MovementProfile` and writes the position once per tick. The demo state machine does order
bookkeeping only:

- `MoveState.enter` snaps the ordered point onto the navigation map and calls `UnitEntity.move`. A
  second order replaces the first, so the unit keeps one speed; it does not add a second velocity.
- `MoveState` goes back to `idle` on `movement_finished` or `movement_failed`.
- Leaving `MoveState` for any other state (the demo `idle` command) calls `UnitEntity.stop()`. A
  state that needs to interrupt movement uses the movement API; no state writes `velocity`,
  `position`, or `global_position`.
- `MoveState` has no `speed` or `acceleration` exports, and `base_unit.tscn` has no
  `NavigationAgent3D`.

`test_unit_movement.gd` covers this: two orders in a row move no faster than `max_speed` and arrive on
the same tick as one order, in 2D and 3D, and the sandbox `Soldier` goes `move` → `idle` once per
finished order.

Performance: `reference_3d` p50 per-tick times, measured headless with seed 1 on a 6 vCPU build VM.
"Legacy" is the M3-01 tree (`NavigationAgent3D` movement). "No clamp" is this task without the
walkability clamp. "Now" is this task as merged. All three ran on the same VM. The reference machine
numbers are in `docs/performance/baseline/report.md`.

| Units | Movement: legacy / no clamp / now | Navigation + physics: legacy / now | Tick: legacy / no clamp / now |
|---|---|---|---|
| 100 | 0.29 / 1.10 / 1.57 ms | 1.11 / 0.55 ms | 1.40 / 1.65 / 2.13 ms |
| 1,000 | 3.47 / 14.1 / 19.3 ms | 18.1 / 6.0 ms | 21.5 / 19.6 / 25.5 ms |

The clamp costs about 5 ms per tick at 1,000 units on the navmesh: about 1.6 ms to build the batch in
GDScript, and the rest in `clamp_moves`. With it, the 1,000-unit tick is about 18 % slower than the
legacy agent tick. At 100 units the tick is still under 2.2 ms. In these M3-02 numbers, navigation +
physics still includes RVO avoidance for the idle `NavigationAgent3D` nodes in the unit scene; M3-08
removed them. The C# stages and
the integration step take about 1.3 ms per tick at 1,000 units. The rest is per-unit GDScript and
transform writes. The M4 snapshot path and the native kernels (M3-05) replace that work.

## Not here yet

- Spatial queries (M3-03). `neighbor_lists_2d` is the interim neighbour search.
- Native separation and avoidance kernels (M3-05). They must match these stages within a stated
  tolerance.
- Formation offsets (M3-06, M3-07). ORCA and other full local avoidance are out of scope for M3.
- Re-planning when the navigation revision changes under a moving unit. Issue a new order for now.
