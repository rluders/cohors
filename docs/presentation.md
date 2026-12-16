# Presentation adapters (M4-04)

`IPresentationAdapter` (C-14) binds one `EntityId` to a visual node and updates it from a
`PresentationSnapshot` (the read side of C-13; the M4-03 `SnapshotBuffer` supplies the real one).

| File | Role |
| --- | --- |
| `addons/cohors/features/presentation/presentation_snapshot.gd` | read-only snapshot surface |
| `addons/cohors/features/presentation/presentation_adapter.gd` | `IPresentationAdapter` contract |
| `addons/cohors/features/presentation/2d/`, `3d/` | `Node2D` / `Node3D` adapters; 2D maps simulation (x, z) to (x, y) |
| `addons/cohors/features/presentation/presentation_bindings.gd` | one binding per ID, adapter pool |

Rules: the adapter reads, never writes, simulation data; interpolation uses only the alpha passed
in; a duplicate bind returns the existing binding; updating an unbound ID is ignored with one warning
per ID; a despawn (ID missing from the snapshot) unbinds and pools the visual. Tests:
`tests/gdscript/test_presentation_adapters.gd`; demo: `demo/presentation/`.

## MultiMesh crowd backend (M4-05)

Thousands of units render through one `MultiMesh` per dimension instead of one node per unit.

| File | Role |
| --- | --- |
| `addons/cohors/dotnet/Presentation/MultiMeshBatchWriter.cs` | packs a committed `SnapshotBuffer` view into the raw `MultiMesh.buffer` layout (interpolated, compacted) |
| `addons/cohors/dotnet/Presentation/MultiMeshFeed.cs` | GDScript handle: owns the `SnapshotBuffer`, batch write API, `pack_2d` / `pack_3d` |
| `addons/cohors/features/presentation/3d/multimesh_presentation_3d.gd` | `MultiMeshInstance3D` backend |
| `addons/cohors/features/presentation/2d/multimesh_presentation_2d.gd` | `MultiMeshInstance2D` backend |
| `addons/cohors/features/presentation/multimesh_capacity.gd` | capacity policy, maximum and memory budget |

- **One batch per update.** `update(alpha)` crosses the C# boundary once, assigns `multimesh.buffer` once, and
  sets `visible_instance_count`. Interpolation uses only the alpha passed in.
- **Compaction.** Instances `0..count-1` are the live entities in slot order, so a despawn leaves no ghost and
  `visible_instance_count` always equals the live count. The whole live range is rewritten each update; the
  cost is reported by the benchmark (a dirty-range write is a later optimisation, not needed at 5,000).
- **Capacity.** The buffer starts at 256 instances and doubles when the live count exceeds it (growth resets
  the engine buffer and the next write refills it). It never shrinks. The maximum is
  `MultiMeshCapacity.MAX_INSTANCES` = 65,536 per backend; live entities beyond it are not drawn and are
  reported in `dropped`.
- **Memory budget.** At most 256 B per instance in 3D (192 B in 2D): the MultiMesh buffer, the C# staging
  array and the packed copy, each 64 B (48 B) per instance. At the 65,536 maximum that is 16 MiB (12 MiB).
- **Mapping.** Simulation (x, y) -> 3D (x, 0, y) or 2D (x, y). Facing is yaw / 2D rotation. Scale is the snapshot
  radius, so meshes are authored with unit radius.
- **Material contract (team color).** Team color is the per-instance MultiMesh `COLOR`, taken from the palette
  set with `MultiMeshFeed.set_team_colors` by team index (modulo palette size). The 3D default material
  (`MultiMeshPresentation3D.default_material()`) sets `vertex_color_use_as_albedo`; a game's own material or
  shader overrides it and must read `COLOR` (multiply `ALBEDO` by it in a spatial shader; canvas items apply
  it to the modulate). Visual state bit 0 hides an instance (zero-scale transform); other bits are reserved.
- **Out of scope.** Per-instance animation, skinning, LOD, selection highlights (M4-06), shadows.

Tests: `tests/csharp/MultiMeshBatchWriterTest.cs`, `tests/gdscript/test_multimesh_presentation.gd`. Demo:
`demo/multimesh/` (1,000 units, 2D and 3D). Benchmark: `benchmarks/scenarios/multimesh_update.gd`
reports `multimesh_update_{2d,3d}_nNNNN` separately from `snapshot_write_nNNNN`; headless (dummy renderer)
numbers on the shared VM at 1,000 / 5,000 units were ~0.16 / ~1.0 ms (3D) and ~0.13 / ~0.9 ms (2D) mean; they
exclude GPU upload and are not a rendering benchmark.
