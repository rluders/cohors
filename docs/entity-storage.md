# SoA entity storage (C-12, M4-02)

Simulation entities live in packed arrays indexed by `EntityId.Index`, not in objects. The storage
is `RTSFramework.Simulation.EntityStorage`
([EntityStorage.cs](../godot/addons/cohors/dotnet/Simulation/EntityStorage.cs)); the ID authority under
it is `EntityIdAllocator`
([EntityIdAllocator.cs](../godot/addons/cohors/dotnet/Simulation/EntityIdAllocator.cs)).

## Allocator (C-01)

Stable index for the lifetime of an entity, a LIFO free list (last freed is reused first), a
generation bump when a freed index is reissued, and `EntityId.Invalid` when no index is left. A stale
ID fails `IsAlive` and every typed accessor. A slot whose generation reached `MaxGeneration` is retired
on free instead of wrapping, like `EntityRegistry`. See [identity.md](identity.md) for the ID layout.

## Components

One array per field, all `HighWater` long in use and `Capacity` long allocated:

| Component | Arrays |
|---|---|
| transform | position x, y, z (float), yaw (float) |
| velocity | x, y, z (float) |
| team | `ushort` |
| radius, speed | `float` |
| path state | `PathStatus` (byte) and waypoint index (int) |
| component mask | `ulong` |

That is 55 bytes per slot, plus 9 for the allocator (generation, alive flag, free list): **64 bytes
per slot**. 2D worlds use x/z (or x/y) and leave the other axis 0.

**Component mask:** 64 bits, so at most **64 components** (`EntityStorage.MaxComponents`). Bits 0–5 are
the built-ins (`TransformBit` … `PathBit`, `UnitMask` is all six); bits 6–63 are free for later
features. Widening the mask is a storage change, not a per-feature one.

## Access

- By ID: `TryGetPosition`, `SetPosition`, … return false for a stale ID and write nothing.
- In batches: `PositionX`, `VelocityX`, … are spans over `[0, HighWater)`, and
  `foreach (var i in storage.Live(requiredMask))` iterates live slots with no allocation (a struct
  enumerator). Spans are valid until the storage grows; do not hold them across `Create`.
- Iteration fixes its range at the start and checks each slot when reached: destroying the current or a
  later entity is safe, and entities created during the pass are not visited by it.
- The arrays belong to the simulation. Never expose them to presentation; snapshots (M4-03) are the
  boundary.

## Growth

Arrays double when full (`EnsureCapacity` grows to an exact size). Growth copies, so indices and data
are preserved; only spans taken earlier are invalidated.

## Memory

`EstimatedBytes` is `Capacity × 64`. At 10,000 units the capacity is 16,384 slots, about 1 MiB, against
the 512 MiB simulation-storage allowance (25 % of the 2 GB 10k budget,
[plan/10](planning/plan/10-performance-budgets.md)). The `entity_storage` benchmark scenario publishes
the capacity and estimate per unit count, and `within_budget_at_10k`, in its manifest.

## Registry

`EntityRegistry` (GDScript, C-02) still owns its own allocator for Node entities; routing it through
this allocator, so Node and simulation entities never share an index, needs a Godot-facing handle for
the allocator and is follow-up work.
