# MultiMesh presentation demo (M4-05)

| Scene | What it shows |
| --- | --- |
| `multimesh_2d.tscn` | 1,000 units in one `MultiMeshInstance2D`, written from a snapshot |
| `multimesh_3d.tscn` | the same through `MultiMeshInstance3D`; same script, same feed |

A 10 Hz fake simulation writes a `SnapshotBuffer` through `MultiMeshFeed`; the backend is updated every frame with
an explicit interpolation alpha. `D` despawns a tenth of the units (instances compact), `S` brings them back.
The on-screen label reports instance count, live count, capacity and the update cost.
