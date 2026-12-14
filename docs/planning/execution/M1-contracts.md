# M1 — Contracts: Identity, Events, Modules — Execution Plan

Goal: stable seams that let gameplay, simulation, editor tooling, and native code coexist without
reaching into each other's internals.

Exit criteria: every Node entity has an `EntityId`; entities can be looked up; modules declare their
inputs, outputs, dependencies, and backends; gameplay events travel through typed channels;
selection and commands speak in IDs; the 2D and 3D demos select and issue move orders by ID.

This milestone is mostly GDScript (light-tier glue). `EntityId` has a C# twin from the start; the
C# simulation allocator (M4-02) takes over ID allocation for both entity kinds. Prototype combat bugs
are not fixed here: M6-01 and M6-02 replace combat (ADR-027).

## Task map

| ID | Task (GitHub issue title) | Tier | Size | Depends on |
|---|---|---|---|---|
| M1-01 | Add `EntityId` with GDScript and C# equivalence tests | GDScript + C# | M | M0-04, M0.5-02 |
| M1-02 | Add the `EntityRegistry` service | GDScript | M | M1-01 |
| M1-03 | Integrate `EntityId` into `BaseEntity` | GDScript | M | M1-02 |
| M1-04 | Add `GameEvent`, `EventChannel`, and the first domain events | GDScript | M | M0-04, M0.5-02 |
| M1-05 | Add `ModuleSpec` and `ModuleRegistry` with validation | GDScript | M | M1-04 |
| M1-06 | Add typed component access to `BaseEntity` | GDScript | S | M1-03 |
| ~~M1-07~~ | ~~Fix combat and selection component call sites and attack range~~ — retired, see below | — | — | — |
| M1-08 | Move selection to `EntityId` and emit selection events | GDScript | M | M1-03, M1-04, M1-06, M0-10 |
| M1-09 | Add the command queue, command resource, and validator seam | GDScript | M | M1-04, M1-08 |
| M1-10 | Add 2D camera and 2D/3D selection integration | GDScript | M | M1-08 |
| M1-11 | Remove the `Signals` autoload and dead controller wiring | GDScript | S | M1-09 |

Ordering: M1-01 → M1-02 → M1-03 → M1-06 is the identity spine. M1-04 → M1-05 is the event/module
spine in parallel. M1-08 joins them; M1-09 and M1-10 follow M1-08; M1-11 is last.

---

## M1-01 — Add `EntityId` with GDScript and C# equivalence tests

**Goal:** one identity value is defined identically in GDScript and C# and survives spawn, despawn,
and reuse.

**In scope**
- Define `EntityId` (C-01) as an index plus a generation, packed into a 64-bit value.
- Reserve index `0xFFFFFFFF` as the invalid sentinel and generation `0` as invalid; the first live
  generation is `1`.
- Expose pack, unpack, validity, equality, and formatting helpers in both languages.
- Add shared test vectors (JSON) and run them from GDScript and C#.
- Document the signed-integer caveat: GDScript integers are signed 64-bit, so the packed value may
  print as negative; masking rules must be explicit and tested.
- Define the generation-wrap policy: skip `0` on wrap and document that a wrapped ID must not alias a
  live entity.

**Out of scope**
- Registry storage and free lists (M1-02).
- Serialization in commands or snapshots (M4).
- Native representation (M2-08 and later).

**Part / tier:** core; GDScript light tier plus C# medium tier for the shared struct.

**Feature slice:** both languages agree on every test vector and on the invalid sentinel.

**Contracts / events:** C-01.

**Touchpoints:** `addons/rts_framework/core/entity_id.gd`,
`addons/rts_framework/dotnet/Core/EntityId.cs`, `tests/data/entity_id_vectors.json`,
`tests/gdscript/`, `tests/csharp/`, `docs/`.

**Acceptance / tests**
- [ ] Pack/unpack round-trips at index 0, 1, max index, and max generation.
- [ ] The invalid sentinel is rejected by `is_valid`.
- [ ] Generation `0` is invalid.
- [ ] The same JSON vectors pass in GDScript and C#.
- [ ] Equality and hashing are stable for dictionary and set keys.

**Depends on:** M0-04, M0.5-02.

**Size:** M.

**Agent notes:** do not use Godot `ObjectID` or Node instance IDs; they are not stable across frames
or worlds. Keep the layout documented in one place so the C++ port can match it later. If the C#
test runner from M0-04 cannot run pure struct tests, use `dotnet test` for this project.

---

## M1-02 — Add the `EntityRegistry` service

**Goal:** a world owns one registry that assigns, reuses, and resolves entity IDs.

**In scope**
- Add an `EntityRegistry` Node (or equivalent scene service) with class registration and a group so a
  world can find it.
- API: register an entity and return an `EntityId`, unregister by ID, resolve ID to entity, test
  containment, iterate live IDs, and report the live count.
- Reuse free indices with a new generation; never return a live ID twice.
- Keep the registry free of Node-specific gameplay logic; it stores references only as the current
  Node-based phase requires.
- Add a `_get_configuration_warnings` check for more than one registry in a scene.
- Add the registry node to the 3D demo so existing units can register.

**Out of scope**
- Data-oriented storage (M4-02).
- Snapshot or network serialization.
- Entity destruction policy; despawn stays with the entity.

**Part / tier:** core; GDScript light tier.

**Feature slice:** two entities receive distinct IDs; despawning one and spawning another reuses the
index with a different generation.

**Contracts / events:** C-02; consumes C-01.

**Touchpoints:** `addons/rts_framework/core/entity_registry.gd`, `demo/sandbox/sandbox_3d.tscn`,
`tests/gdscript/`, `docs/`.

**Acceptance / tests**
- [ ] Register and resolve round-trips.
- [ ] Unregister removes resolution and decrements the count.
- [ ] Index reuse bumps the generation.
- [ ] Lookup of a stale ID fails safely.
- [ ] Iteration order is deterministic for tests.
- [ ] A scene with two registries reports a configuration warning.

**Depends on:** M1-01.

**Size:** M.

**Agent notes:** one registry per world, not one autoload. Do not make the registry a gameplay
manager; it is identity infrastructure. If the registry is missing at runtime, log one clear warning
and leave the entity unregistered rather than crashing.

---

## M1-03 — Integrate `EntityId` into `BaseEntity`

**Goal:** every entity that enters the scene receives an ID and releases it on exit.

**In scope**
- Register on ready, after the entity joins its groups, and unregister when it leaves the tree.
- Expose the ID and validity through `BaseEntity`. Do not add Node-based compatibility accessors.
- Ensure subclass `_ready` implementations call the base implementation (audit `UnitEntity`,
  `BuildingEntity`, `ResourceEntity`).
- Update the 3D demo and the 2D demo unit to register correctly.
- Emit `EntitySpawned`/`EntityDespawned` (E-01) only once M1-04 is merged; otherwise leave a
  named follow-up in the PR.

**Out of scope**
- Moving entities to a data-oriented store.
- Changing movement, selection, or combat.
- Persisting IDs across runs.

**Part / tier:** entities; GDScript light tier.

**Feature slice:** the demo prints or exposes a stable ID per unit for its lifetime, and a new unit
after despawn gets a new generation.

**Contracts / events:** consumes C-01 and C-02.

**Touchpoints:** `addons/rts_framework/entities/base_entity.gd`,
`addons/rts_framework/entities/unit_entity.gd`, other entity subclasses, `demo/sandbox/sandbox_3d.tscn`,
`demo/sandbox/` (2D), `tests/gdscript/`.

**Acceptance / tests**
- [ ] A unit registers exactly once.
- [ ] Removing the unit unregisters exactly once.
- [ ] Calling the accessor after removal returns an invalid ID.
- [ ] Subclasses that override `_ready` still register.
- [ ] No existing scene needs a manual ID assignment.

**Depends on:** M1-02.

**Size:** M.

**Agent notes:** use the tree-exiting notification rather than assuming `_exit_tree` ordering. Avoid
storing the registry as a hard singleton; resolve it once per entity and cache it. The demo must not
crash if the registry is absent.

---

## M1-04 — Add `GameEvent`, `EventChannel`, and the first domain events

**Goal:** modules emit and consume typed events through an editor-wireable channel instead of reaching
for each other.

**In scope**
- Add a `GameEvent` Resource envelope with an event name, subject entity ID, secondary entity ID,
  world position or target variant, and a payload dictionary. Subclasses are allowed later but not
  required for the first events.
- Add an `EventChannel` Resource with subscribe, unsubscribe, and emit methods, plus a signal that
  editor-wired listeners can connect to.
- Define and document the first events: `EntitySpawned`, `EntityDespawned`, `EntitySelected`,
  `EntityDeselected`, `SelectionChanged`, `OrderIssued`, `OrderCompleted`, `OrderFailed`.
- Add validation warnings for duplicate subscriptions and for emitting with no subscribers.
- Add a headless test that subscribes, emits, receives, and unsubscribes.

**Out of scope**
- Rewiring existing signals (M1-11).
- Network replication, event ordering guarantees across threads, or persistence.
- Simulation-batched events (M4).

**Part / tier:** events; GDScript light tier.

**Feature slice:** a listener on a channel receives an event emitted by an unrelated node, with no
direct reference between them.

**Contracts / events:** C-04; E-01, E-02, E-03 (definitions).

**Touchpoints:** `addons/rts_framework/core/events/`, `tests/gdscript/`, `docs/`.

**Acceptance / tests**
- [ ] Subscribe and unsubscribe are idempotent and safe.
- [ ] A channel can be saved and loaded as a Resource.
- [ ] Emitting a malformed event is rejected with a clear error.
- [ ] Event names are constants, not raw strings at call sites.
- [ ] No global autoload is required to use a channel.

**Depends on:** M0-04, M0.5-02.

**Size:** M.

**Agent notes:** one channel per domain is enough for now; do not build a global bus. Keep the
envelope small; typed subclasses can be added without breaking the base. The channel must not retain
freed Nodes: validate the callable target before emitting. Event delivery is synchronous for now.

---

## M1-05 — Add `ModuleSpec` and `ModuleRegistry` with validation

**Goal:** a module declares what it consumes, produces, requires, and which backend it uses, and the
registry rejects invalid configurations.

**In scope**
- Add a `ModuleSpec` Resource: stable ID, display name, inputs, outputs, dependencies, backends,
  enabled flag, and an optional configuration Resource.
- Add a `ModuleRegistry` service that registers specs, reports duplicates, missing dependencies, and
  dependency cycles.
- Emit `ModuleRegistered` and `ModuleWarning` (E-10).
- Surface configuration warnings in the editor and in a headless validation run.
- Seed the registry with the modules that exist today (selection, command, vision, construction,
  combat, resource) as *descriptions only*; do not change their behavior.

**Out of scope**
- Auto-enabling or disabling modules at runtime.
- Backend instantiation and lifecycle.
- Editor dock UI (M7-01).
- Third-party module packaging.

**Part / tier:** core; GDScript light tier.

**Feature slice:** adding a valid spec raises `ModuleRegistered`; a cycle or missing dependency raises
a precise warning with both module IDs.

**Contracts / events:** C-05; E-10.

**Touchpoints:** `addons/rts_framework/core/modules/`, `addons/rts_framework/core/rts_controller.gd`
(optional registry reference), `tests/gdscript/`, `docs/`.

**Acceptance / tests**
- [ ] Duplicate IDs are rejected.
- [ ] A missing dependency is reported by ID.
- [ ] A dependency cycle is reported once, not per node.
- [ ] Enable/disable changes the reported active set.
- [ ] Validation runs headless and returns a non-zero result on error.

**Depends on:** M1-04.

**Size:** M.

**Agent notes:** keep the registry declarative. It must not become a service locator. Backends are
named, not instantiated, until M2 and M3. Do not encode module order as registration order; use the
dependency graph.

---

## M1-06 — Add typed component access to `BaseEntity`

**Goal:** components are resolved by type, not by guessing a node name.

**In scope**
- Add a type-based lookup that matches a component script or class and supports subclass matching
  (for example a melee attack component satisfies an attack query).
- Delete the string-based lookup and switch every remaining caller (selection manager, projectile,
  melee attack) to the typed lookup in the same PR; callers keep their current behaviour.
- Make `has_component` consistent with the typed lookup.
- Add tests with components renamed in the scene to prove the lookup is name-independent.
- Document the access pattern for framework and user code.

**Out of scope**
- Fixing prototype combat logic (replaced by M6-01/M6-02).
- Caching or component dependency injection.
- Replacing the component Node model with ECS.

**Part / tier:** entities; GDScript light tier.

**Feature slice:** a component still resolves after its node is renamed, and a subclass resolves as
its base type.

**Contracts / events:** C-22.

**Touchpoints:** `addons/rts_framework/core/base_component.gd`,
`addons/rts_framework/entities/base_entity.gd`, `tests/gdscript/`, `docs/`.

**Acceptance / tests**
- [ ] Typed lookup finds a component by class and by base class.
- [ ] Renaming the node does not change the result.
- [ ] No string-based component lookup remains in the addon or demos.
- [ ] Missing components return null without an error.
- [ ] `has_component` agrees with the lookup.

**Depends on:** M1-03.

**Size:** S to M.

**Agent notes:** avoid `get_node("Components/" + name + "Component")`; that is the bug being fixed.
GDScript needs care when comparing scripts; cover inheritance in a test. Do not change component
priority when more than one component matches; return the first in deterministic scene order.

---

## M1-07 — Retired

*Fix combat and selection component call sites and attack range* is retired under ADR-027. The
selection call-site change moved into M1-06. The prototype combat bugs (invalid
`AttackComponent.in_range`, the `damageable_comonent` typo, the attack-range export) are not fixed in
place: M6-01 and M6-02 replace the combat components. The defects are listed on the website's
*Prototype status* page. Close GitHub issue #72 as superseded.

---

## M1-08 — Move selection to `EntityId` and emit selection events

**Goal:** selection returns stable IDs, resolves visuals through the registry, and publishes selection
events.

**In scope**
- Store the selection as an insertion-ordered set of `EntityId` values. Remove the Node-array
  selection API.
- Resolve clicked and box-selected entities through the registry and the input seam, not the `units`
  group scan.
- Filter by team through the entity data, not group membership.
- Emit `EntitySelected`, `EntityDeselected`, and `SelectionChanged` on the selection channel.
- Transitional wiring: keep updating the `team_<n>_selected` group, privately, only so the
  prototype `CommandManager` keeps dispatching; M1-09 deletes it.
- Add tests with a fixed camera for click selection, box selection, team filtering, and deselection.

**Out of scope**
- Removing the team groups (M1-09).
- 2D camera controls (M1-10).
- Drag-box visuals or HUD changes.

**Part / tier:** selection; GDScript light tier.

**Feature slice:** selecting a unit yields its ID, and subscribing to the channel reports the same
selection without touching the selection manager.

**Contracts / events:** consumes C-01, C-02, C-03, C-04; E-02.

**Touchpoints:** `addons/rts_framework/features/selection/selection_manager.gd`,
`addons/rts_framework/features/selection/selectable_component.gd` (only if signals need forwarding),
`tests/gdscript/`, `docs/`.

**Acceptance / tests**
- [ ] Click and box selection return the IDs of the units under the cursor or box.
- [ ] A stale ID in the selection is dropped safely after despawn.
- [ ] Team filtering excludes other teams.
- [ ] Selection events fire once per actual change, not once per frame.
- [ ] The 3D demo selects and deselects through the ID selection.

**Depends on:** M1-03, M1-04, M1-06, M0-10.

**Size:** M.

**Agent notes:** do not rebuild the whole selection list every frame. Compare sets and emit only on
change. Selection order matters for command targeting; keep insertion order.
The empty `units` group scan is the performance issue that M3 and M4 address.

---

## M1-09 — Add the command queue, command resource, and validator seam

**Goal:** input creates a command, the validator accepts or rejects it, and execution consumes an
ordered queue instead of a direct group call.

**In scope**
- Add a `Command` Resource: type, issuing team, recipient entity IDs, target entity ID or target
  position, payload, and issuer metadata. A selection-wide order captures every selected ID; an
  order with no recipients is invalid.
- Add a per-team `CommandQueue` with enqueue, peek, drain-valid, and clear; preserve order.
- Add a validator contract with built-in checks: team ownership, recipients exist and are alive and
  owned by the issuing team, target exists and is alive, target kind is valid for the command, and
  the target is within map bounds.
- Change `CommandManager` to build commands and enqueue them; validate before dispatch.
- Replace the every-frame hover raycast with an event-driven or throttled target update.
- At dispatch, resolve the recorded recipient IDs through the registry and invoke the unit handler
  only for those recipients that still pass validation.
- Delete the `call_group("team_%d_selected", ...)` dispatch and the `team_<n>_selected` groups, including
  the transitional wiring left by M1-08.
- Emit `OrderIssued` for accepted commands and `OrderFailed` with a reason for rejected ones.
- Add tests for ordering, validation reasons, and idle raycast suppression.

**Out of scope**
- Executing commands in C# (M4-06).
- New command types beyond the ones the demo uses.

**Part / tier:** command; GDScript light tier, with the contract shaped for a C# executor later.

**Feature slice:** right-clicking issues one validated move or attack command, and an invalid target
produces an `OrderFailed` event instead of a silent no-op.

**Contracts / events:** C-06; E-03.

**Touchpoints:** `addons/rts_framework/features/command/`, `addons/rts_framework/core/events/`,
`tests/gdscript/`, `docs/`.

**Acceptance / tests**
- [ ] Commands execute in enqueue order.
- [ ] Dispatch delivers each order only to its recipient IDs; a single-recipient order does not fan
      out, and a selection-wide order reaches captured IDs even if selection changes before dispatch.
- [ ] An invalid command is rejected with a specific reason and never dispatched.
- [ ] No raycast occurs while the mouse is still.
- [ ] A full queue is reported, not silently dropped.
- [ ] The 3D demo still moves and attacks.
- [ ] The queue is clearable on deselect or team change.
- [ ] No `call_group` dispatch or `team_<n>_selected` group remains.

**Depends on:** M1-04, M1-08.

**Size:** M.

**Agent notes:** validation must not mutate the world. Keep the validator pure and pass a read-only
view of the registry. The current command manager emits no `command_issued` signal even though
`RTSController` connects one; do not add a second dead signal, use the event channel.

---

## M1-10 — Add 2D camera and 2D/3D selection integration

**Goal:** the 2D demo can select with the same selection logic as the 3D demo, and both cameras share
input.

**In scope**
- Add a 2D camera controller with pan, zoom, edge scroll, and map bounds using the existing input
  actions.
- Point the 2D demo at the input seam from M0-10 and the selection manager from M1-08.
- Verify box selection and click selection in 2D with the adapter positions.
- Keep the 3D camera behavior unchanged.
- Add a headless integration test that selects the 2D demo unit.
- Document the camera settings that differ between 2D and 3D.

**Out of scope**
- Rotating a 2D camera (not meaningful).
- Camera shake, follow, or cinematic modes.
- Console input glyphs.

**Part / tier:** selection and camera; GDScript light tier.

**Feature slice:** the 2D demo selects a unit and moves the camera with the same actions as the 3D
demo.

**Contracts / events:** C-03; E-02.

**Touchpoints:** `addons/rts_framework/features/camera/`, `demo/selection/`, `tests/gdscript/`,
`docs/`.

**Acceptance / tests**
- [ ] 2D click selection returns the correct ID.
- [ ] 2D box selection respects the rectangle and team filter.
- [ ] The 2D camera clamps to bounds and zooms within limits.
- [ ] The 3D camera behavior is unchanged.
- [ ] No script calls `get_viewport().get_camera_3d()` outside the 3D adapter.

**Depends on:** M1-08.

**Size:** M.

**Agent notes:** projection in 2D is a direct canvas transform; do not fake a 3D ray. Use the same
input actions so demo documentation stays shared. Edge scrolling needs a window size; clamp the
margin so a tiny test window still works.

---

## M1-11 — Remove the `Signals` autoload and dead controller wiring

**Goal:** no global placeholder state remains; cross-module wiring goes through channels and IDs.

**In scope**
- Delete `core/signals.gd` and its autoload entry in `project.godot`.
- Remove the dead `units_selected` and `command_issued` connections in `RTSController`; subscribe to
  the selection and command channels instead.
- Keep node-local signals (state machine, damage, queue) local; E-08 is explicitly not global.
- Add a CI grep gate that rejects `call_group` dispatch and any `Signals.` reference.
- Add regression tests that a move order reaches exactly the command's recipient IDs.

**Out of scope**
- Removing the `units`, `entities`, or `surface` groups still used by other systems (M4-06 removes
  the scans).
- The C# command executor (M4-06).

**Part / tier:** events and command; GDScript light tier.

**Feature slice:** the project runs with no `Signals` autoload, and the controller reacts to selection
and order events from channels.

**Contracts / events:** C-04, C-06; E-02, E-03, E-08 (local only).

**Touchpoints:** `addons/rts_framework/core/rts_controller.gd`, `addons/rts_framework/core/signals.gd`
(deleted), `project.godot`, `.github/workflows/`, `tests/gdscript/`.

**Acceptance / tests**
- [ ] No `Signals` autoload, file, or reference remains.
- [ ] `RTSController` has no connection to a signal that is never emitted.
- [ ] The grep gate fails a PR that adds `call_group` dispatch.
- [ ] The 2D and 3D demos still select and move.

**Depends on:** M1-09.

**Size:** S.

**Agent notes:** delete, do not shim (ADR-027).

---

## M1 completion checklist

- [ ] Every entity has a stable ID with generation.
- [ ] The registry resolves and recycles IDs safely.
- [ ] Components are resolved by type.
- [ ] Selection and commands use IDs.
- [ ] Events travel through channels, not global placeholder state.
- [ ] Modules declare inputs, outputs, dependencies, and backends.
- [ ] The 2D and 3D demos both select and issue commands.
- [ ] No task in this milestone added per-entity per-frame cross-tier work.
