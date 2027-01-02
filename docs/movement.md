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
| `addons/cohors/dotnet/Movement/NativeSteering.cs` | `SteeringImplementation` and the bridge to the native kernels (M3-05) |
| `native/rts_core/include/rts_core/steering.hpp`, `native/rts_core/src/steering.cpp` | the C++ port of the stages and the pipeline (M3-05) |
| `native/godot_extension/src/cohors_steering.*` | `CohorsSteering`, the extension class over the C++ kernels |
| `addons/cohors/features/movement/movement_profile.gd` | `MovementProfile`, the configuration as an authorable `Resource` |
| `addons/cohors/dotnet/Movement/MoverBatchWorkspace.cs` | the per-unit state between ticks and the batched step over it (#568) |
| `addons/cohors/features/movement/unit_mover.gd` | `UnitMover`, one unit's order and signals, and its view of that state, on its simulation plane (M3-02) |
| `addons/cohors/features/movement/movement_system.gd` | `MovementSystem`, the single movement owner of a world (M3-02) |
| `addons/cohors/entities/unit_entity.gd`, `unit_entity_2d.gd` | the 3D and 2D units; both drive a `UnitMover` |
| `tests/csharp/SteeringStagesTest.cs`, `tests/gdscript/test_movement_backend.gd` | stage tests and wrapper tests |
| `tests/gdscript/test_unit_movement.gd` | unit regression tests: arrival, failure, walls, stuck recovery, 2D/3D parity |
| `tests/gdscript/test_movement_system_domains.gd` | movement domains in the system: ground, water and air units, per-domain batches and clamps, the `demo/domains/` scenes (M11-01) |
| `tests/gdscript/test_domains_matrix.gd` | the game test matrix rows on the `demo/domains/` map: ridge, lake, structure, altitude, line of fire and vision (#346) |
| `native/rts_core/tests/test_steering.cpp`, `tests/gdscript/test_native_steering.gd` | native kernel tests and the managed/native equivalence tests |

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
`avoidance_weight`. `steering_backend` picks where desired velocities are computed; see
[Native steering](#native-steering-m3-05). The defaults are at 3D scale, so scale them for a 2D profile. The "Entity timers"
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
| `integrate_limited_2d(positions, velocities, desired, facings, limits, delta)` / `integrate_limited_3d(...)` | the same with per-agent limits: `limits` holds `max_speed, max_acceleration` per agent, or is empty for the profile's (#342) |
| `bind_attributes(attributes, max_speed_attribute, max_acceleration_attribute)` | `""` or the error name; binds an `AttributeBridge` and attribute IDs (-1: keep the profile value); null unbinds; kept across `prepare()` |
| `resolve_limits(entities)` | `PackedFloat32Array`, `max_speed, max_acceleration` per entity: the profile values through its modifiers, the profile values without a binding or for an unknown entity |
| `neighbor_lists_2d(positions, radius)` | `[neighbor_offsets, neighbor_indices]`: every other agent within `radius` (inclusive), nearest first, ties by index, from the spatial hash (C-10) of the steering backend (the C++ one when steering is native); works unprepared |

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
navigation map. For several movement domains (ground, water, air; M11-01), set `domain_navigation` to a
`DomainNavigation` with one backend bound per domain instead; `navigation_backend` is then not read. A
unit's domain is the `domain` of its `navigation_profile` (ground without one). Without
`domain_navigation`, the system serves the ground domain with `navigation_backend` through a ground-only
`DomainNavigation`, which answers exactly what the backend answers. `UnitEntity` (3D) and `UnitEntity2D` (2D) find the system through its group, as they
find the `EntityRegistry`. Each unit registers a `UnitMover` that wraps its spatial adapter, so every
step below works on the simulation plane, (x, y) in 2D and (x, z) in 3D. 2D and 3D units run the same
code, and a test checks that their trajectories match.

Once per physics tick (`step(delta)`; turn `auto_step` off to drive it yourself), the system:

1. Answers pending orders with one `DomainNavigation.find_routes` call: one `find_paths` batch on the
   backend of each unit's domain, never across domains. It sends at most each domain backend profile's
   `query_budget` queries per tick, and the rest wait. An empty path fails the order with
   `unreachable`. A missing backend, an unregistered or unbound domain, a backend of the other
   dimension, or a `navigation_profile` the domain refuses (`validate_query`) fails it with
   `no_navigation`.
2. Steps the units in groups of one `MovementProfile` and domain, with one
   `MoverBatchWorkspace.step_group` call per group (see [per-unit state](#per-unit-state-568)). The
   group uses a `MovementBackend` bound to its profile, so units of different domains never separate from each other. Units without a
   profile share `MovementProfile.shared_default()`, so they batch together. The system reads an edited
   profile again on its next tick.
3. Keeps every step on walkable ground with one clamp batch (the C-07 `clamp_moves` rule) per group on the backend of
   the group's domain (a boat is not held by the ground map),
   whatever moved the unit: its path, separation, a stuck side-step, or a passive push. A step into
   blocked ground slides along x or along y (z in 3D), or stops. The unit's velocity becomes the step
   it really made, so a unit held against a wall reads as stuck. A unit that is already on blocked
   ground (a wall was added under it) may step out of it.
4. Writes each moved host's position and facing, by the rules of `SpatialAdapter2D` and `SpatialAdapter3D`.
   A unit that stands still is not written to.
5. Emits the unit signals, in registration order, after the whole batch is applied.

### Per-unit state (#568)

A registered mover owns a slot in the system's `MoverBatchWorkspace` (C#). Everything that changes every
tick lives there, in arrays indexed by slot: the host node, path and cursor, velocity, facing, effective max
speed, and the timers below. GDScript sends it changes (an order, a path, an external velocity) and gets
events back (finished, passive movement), so a tick in which no order starts or ends runs no GDScript per
unit. `UnitMover.velocity`, `facing`, `cursor`, and `max_speed` read the slot; a mover that unregisters takes
the values with it. The groups are kept between ticks and rebuilt when a mover registers, unregisters, or
changes its profile or domain.

Two rules for changing this code:

- The stage buffers are shared by all groups and only grow. Pass a span of the group's size, never the whole
  buffer: otherwise a small group stepped after a larger one gets a batch of the wrong size.
- The sliding sums (stuck speeds, facing) keep their rounding between ticks, so the order of their additions
  and subtractions is part of the result.

With the native kernels, `CohorsSteering.compute_crowd_velocities_2d` finds the neighbours and computes the
desired velocities in one call. The neighbour rows are the largest arrays of a crowd's tick; as managed
arrays they landed in the large object heap and caused Gen2 collections. `get_step_timings()` then reports the
neighbour query under `steering`, and `neighbors` is 0. An extension built before #568, and managed steering,
use the two separate calls.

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
| Stuck prevention | Over `stuck_window_ticks`, the mover compares the actual speed with the speed that the target stage asked for (`max_speed` while seeking, less while arriving). Below `stuck_speed_fraction`, a unit with no neighbour inside its separation radius side-steps at `max_speed` for `stuck_side_ticks` ticks; a unit in a crowd does not (M3-09). It steps perpendicular to its waypoint, on the side away from the previous point. If the unit is already nearer the next point than its waypoint is, it skips the waypoint instead, because the waypoint lies inside an obstacle the path does not know about. Inside `arrival_radius` of the goal, a stuck unit finishes, because other units crowd the goal. |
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
removed them, and `tools/ci/check-legacy-patterns.sh` keeps them out (M3-09). The C# stages and
the integration step take about 1.3 ms per tick at 1,000 units. The rest was per-unit GDScript and
transform writes, which #568 moved to the [batched workspace](#per-unit-state-568).

## Speed modifiers (#342)

The `MovementSystem` reads a unit's speed from attributes when an `AttributeBridge` is bound, so a slow, a
root or a speed buff changes how fast the unit moves without the game wiring movement by hand:

```gdscript
attributes.configure([{"id": 0, "key": "movement_speed", "unit": "m/s", "default": 1.0, "min": 0.0, "max": 100.0}])
movement_system.bind_attributes(attributes, "movement_speed")  # "" or the error name
# A slow on one unit: x0.5 of its profile max_speed until the modifier is removed.
attributes.add_modifier_batch(PackedInt64Array([unit.entity_id]), 0, 1, 0.5, source, 0, 0, -1)
```

- Per tick and profile group, the system packs the units' `entity_id`s and makes one `resolve_limits` call
  (`MovementAttributes.Resolve` per unit, no allocation per unit). The profile's `max_speed` and
  `max_acceleration` are the base and the unit's modifiers apply over them; see
  [attributes.md](attributes.md) ("Movement consumer"). Without a binding the batch is skipped.
- The desired velocities are still computed at the profile's `max_speed`, natively or in C#. Every stage
  and the final cap are linear in `max_speed`, so the system scales each one by
  `effective / profile max_speed` (only when a binding is set), which is what a profile with the unit's speed gives
  (`test_desired_velocities_scale_linearly_with_max_speed`). The forced side-step uses the effective speed.
- `integrate_limited_2d` caps each unit at its own speed and acceleration.
- `UnitMover.max_speed` is the effective speed of the tick. Stuck prevention compares against it, so a
  slowed unit is not taken for stuck, and a rooted one (speed 0) is never stuck: it keeps its order and
  goes on when the root is lifted.
- Units the set does not know, and every unit without a binding, move exactly as before
  (`test_units_without_attributes_move_exactly_as_without_a_binding`).

Cost: the crowd benchmark has a committed `bound` variant (`--variant bound`, #357): every unit is bound,
with a ×1.0 `movement_speed` modifier, at 1,000 and 2,000 units. Packing every unit's `entity_id` in GDScript
and making one `resolve_limits` call per group cost 1.7–3.2 ms of `gather` per tick at 1,000 units. So the
system keeps each group's resolved limits and per-unit scale and reads them again only when the attribute set's
`get_revision()` changes, a unit registers or unregisters, the group's units change, the profile is edited, or
`bind_attributes()` is called (after reconfiguring the bridge, call it again). A bound crowd whose modifiers do
not change now costs within the VM's noise of an unbound one; the numbers and the budget verdict are in
[performance/crowd](performance/crowd/README.md#bound-variant-and-2000-units-357).
`MovementAttributes.Resolve` itself allocates nothing (`ResolveDoesNotAllocate`).

The movement demo (`demo/movement/`) binds a `movement_speed` attribute: S slows every unit, R roots the first.
`test_movement_attributes.gd` and `MovementAttributesTest.cs` cover slows, roots, buffs, removal,
acceleration and units without attributes.

## Native steering (M3-05)

The desired-velocity pipeline also runs in the C++ core (`rts_core::compute_desired_velocities`),
exposed by the extension class `CohorsSteering`. The entity still owns integration: only the
desired velocities move to C++.

| Stage | C# (`SteeringStages`, `SteeringPipeline`) | C++ (`rts_core/steering.hpp`) |
|---|---|---|
| Seek, Arrive | yes, the reference | yes, inside the batch pipeline only |
| Separation | yes | yes |
| Avoidance | yes | yes |
| Sum and cap (the pipeline) | yes | yes, same order |
| Integration (`MovementIntegrator`), `PathCursor` | yes | no, it stays in C# |

The C++ port keeps the stage order, the neighbour order, the zero-length rules, the tie-breaks, and
the operation order of every expression, in single precision. Separation and avoidance need the
neighbour and obstacle data, which makes them the expensive part. Seek and arrive are cheap, but the
native pipeline needs them for the sum and for the avoidance heading, so it runs them as well. The
C# stages stay as the reference and the fallback.

**The switch.** `MovementProfile.steering_backend` selects the implementation when `prepare()` reads
the profile:

| Value | Meaning |
|---|---|
| `STEERING_AUTO` (0, default) | native when the `cohors_native` extension is loaded, else managed |
| `STEERING_MANAGED` (1) | the C# stages; always available, use it to compare |
| `STEERING_NATIVE` (2) | the C++ kernels; `prepare()` returns false and pushes an error when the extension is not loaded |

`MovementBackend.get_steering_backend()` returns `"native"` or `"managed"`. The packed layout, the
results, and the empty-on-error rule are the same for both. With the native backend, the whole batch
crosses the language boundary in one call. The extension copies the vector arrays into scratch
buffers that it reuses between calls and reads the integer and float arrays in place, so nothing is
allocated per agent.

**Neighbours.** The kernels take neighbour lists; they do not search. In the `MovementSystem` the lists
come from `MovementBackend.neighbor_lists_2d`, which refills the spatial hash (C-10) every tick with one
position batch and one neighbour batch. It uses the C++ hash (`CohorsSpatialHash`, M3-04) when the
steering backend is native and the C# `SpatialHash` when it is managed. Both give identical rows (M3-04
equivalence), so the steering switch changes where the work runs, not the result.

**Equivalence.** `tests/gdscript/test_native_steering.gd` compares the two backends on 100 generated
crowds of 1 to 80 agents and on one crowd of 1,000 agents, in 2D and 3D. The crowds include
coincident agents, agents listed as their own neighbour, and agents inside obstacles. The tolerance is
**1e-4 units per second per component**. Because the port keeps the C# operation order, the observed
difference is 0 on the reference machine. The tolerance only absorbs differences in compiler
rounding (for example fused multiply-add on other targets). The suite also checks that repeated calls
with the same input order give identical results.

**Benchmark.** The `steering_backends` scenario ([benchmarks](benchmarks.md)) times one batch call
per backend for 100 to 2,000 agents through a choke point. The reference workload is 1,000 agents.
Results from one run (seed 1, 20 warm-up and 120 measured frames, three runs, Godot 4.8 .NET, Release
extension), measured on the shared 6-vCPU build VM and not on the reference hardware, in ms per batch
call:

| Agents | managed p50 / p95 / p99 | native p50 / p95 / p99 | p50 gain |
|---:|---:|---:|---:|
| 100 | 0.496 / 0.544 / 0.625 | 0.056 / 0.074 / 0.098 | 8.9× |
| 500 | 2.476 / 2.654 / 3.353 | 0.182 / 0.226 / 0.320 | 13.6× |
| **1,000** | **4.890 / 5.323 / 6.779** | **0.330 / 0.420 / 0.969** | **14.8×** |
| 2,000 | 9.782 / 10.607 / 12.619 | 0.613 / 0.751 / 1.430 | 16.0× |

The native time includes the marshalling of the packed arrays across the C#/C++ boundary.

```sh
godot --headless --path godot --script res://benchmarks/benchmark_runner.gd -- \
	--scenario steering_backends --seed 1 --warmup 20 --frames 120 --runs 3
```

## The 1,000-unit crowd (M3-09)

`demo/crowd/` (`crowd_2d.tscn`, `crowd_3d.tscn`) and the benchmarks `crowd_2d` / `crowd_3d` run 1,000
units through a choke point and back with the path described above: grid paths, one `MovementSystem`
step per tick, neighbour lists from the spatial index, native or C# steering (`--steering`, or `S` in the
demo), and a grid `FormationLayout` for each group order. All 1,000 units finish both legs in 2D and 3D
with either backend. The first run deadlocked: the stuck-prevention side-step pinned 58 units against the
wall, so a stuck unit with neighbours inside its separation radius no longer side-steps.
The report and the budget comparison, up to 10,000 units (#568), are in
[performance/crowd](performance/crowd/README.md). `MovementSystem.get_step_timings()` returns the cost
of the last step by phase (`STEP_PHASES`).

## Not here yet

- ORCA and other full local avoidance are out of scope for M3.
- Re-planning when the navigation revision changes under a moving unit. Issue a new order for now.
