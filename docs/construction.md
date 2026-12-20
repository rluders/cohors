# Building placement and construction sites (M8-04)

Placement is a world transaction: a **preview** is read-only, a **commit** revalidates against the current
world and reserves the footprint atomically, and the accepted placement becomes a **construction site** that
builders (or the simulation tick) advance with integer work. The module reports what happened and never
spawns anything: **the game listens for `Completed`, instantiates the building and binds it to the
reservation token.** It is plain C# (no Godot types, no scenes), like [production queues](production.md),
which it does not replace: a production queue makes items, a site puts one building in the world.

## Pieces

All under `addons/cohors/dotnet/Construction/`.

| Piece | Role |
|---|---|
| `Footprint`, `PlacementShape` | A polygon in local units around the pivot; `ToWorld(position, rotation)` gives the shape the adapter sees. Quarter turns are exact. |
| `IPlacementWorld` | The host adapter: read-only `Query`, atomic `TryReserve`, `Release`, `IsReserved`, `Revision`. |
| `IPlacementConstraint` | Game rules (terrain, slope, proximity, territory, regions). `DelegatePlacementConstraint` wraps a lambda. |
| `PlacementRequest`, `PlacementResult` | The request/result contract: status, first `Reason`, every `Violation`, the world revision. |
| `PlacementValidator` | Read-only validation: request, owner, footprint against the world, then constraints in registration order. |
| `ConstructionSystem` | `Preview`, `Commit`, `CommitBatch`, `Contribute`, `Cancel`, `Fail`, `Step`, and the event sink. |

## The adapter (no grid assumed)

The host implements `IPlacementWorld` over whatever it has: a navigation grid (C-08 can be one adapter), hex
cells, a continuous index. The framework never rasterises a footprint; the adapter decides what the polygon
covers and what counts as overlap. Requirements:

- `Query` changes nothing. `TryReserve` reserves the whole footprint or nothing; two overlapping reservations
  never both succeed. A host that cannot guarantee that must not implement the interface (the commit would
  otherwise be best-effort).
- `Release` returns true only for the call that released a live token.
- `Revision` changes whenever occupancy or terrain changes.

**2D and 3D.** The first slice is ground-plane footprints: 2D maps XY to `(X, Y)`; 3D maps XZ with
`PlacementPoint.FromXZ`. The same request, validator and system run in both. Stacked floors and arbitrary
vertical volumes are out of scope.

## Placement

- `Preview(request)` never mutates the world or any site. It ignores `ExpectedRevision`.
- `Commit(request)` revalidates with the same code, then reserves. A preview never authorises a commit; set
  `ExpectedRevision` to the revision a preview returned to make the commit fail as `StaleRevision` if the world
  moved on.
- Reasons: `InvalidRequest`, `NoWorld` (no adapter), `StaleOwner`, `OutOfBounds`, `Occupied`, `Constraint`
  (the constraint's name is in the violation's `Source`), `StaleRevision`, `DuplicateRequest` (a live site
  already has that `RequestId`), `ReservationFailed` (the adapter refused; nothing is created).
- `CommitBatch` commits in ascending `RequestId` order (ties keep input order), so of two overlapping requests
  the lower ID always wins, on every run.
- Constraints must be pure; exceptions they throw propagate, they are not swallowed.

## Site lifecycle

`Reserved → UnderConstruction → Completed`; `Reserved` and `UnderConstruction` can become `Cancelled` or
`Failed`. A site records its `SiteId` (sequential from 1 in commit order), owner, definition key, reservation
token, integer required/completed work, state and revision. `TryGetSite` returns a read-only copy.

- `Contribute(site, builder, amount, tick)`: zero or negative work and an invalid builder are rejected;
  a repeat of site+builder+tick is `Duplicate`, an older tick is `StaleTick`; work beyond what is left is
  clamped. The first applied work starts the site; reaching the requirement completes it. Who may build, at
  what rate, and which builder goes where is game policy; the system holds none.
- `Step()` is the simulation tick: it adds each site's `PassiveWorkPerTick` (default 0) in site-ID order,
  then advances `Tick`. Call it once per fixed step, after `SimulationWorld.Step`.
- `Cancel` / `Fail` release the reservation exactly once and are rejected for an unknown or final site.
- **Completion** fires once. The `Completed` event carries the final `ConstructionSiteInfo` with the
  reservation token; ownership of the occupancy moves to the host, which spawns the building, binds it to the
  token, and calls `IPlacementWorld.Release` when that building is destroyed. The system does not release it.
- Sinks run synchronously and may call `Cancel`/`Fail`. A site a sink ended during `Started` is not also
  completed, and `Step` walks a snapshot so a removed site never makes another skip its passive work.
- Final sites are forgotten (the host keeps the event's `ConstructionSiteInfo`); a request ID can be reused
  once its site ended.

## Events

Transition-only, no per-frame progress: `Placed`, `Started`, `Completed`, `Cancelled`, `Failed`, each with
the site copy, the tick, a detail string, and `ReservationReleased` (true when a cancel/fail released the
reservation). Progress is read from `TryGetSite` or the `Contribute` result. No catalog ID is assigned yet.

Tests: `tests/csharp/ConstructionSystemTest.cs` (grid adapter, gridless box adapter, refusing adapter).

## Not here

Placement UI, ghosts, cursor, effects, builder AI and assignment, a GDScript facade for the adapter, a demo
scene, and a builder-task adapter (#214 can consume `Contribute` later).
