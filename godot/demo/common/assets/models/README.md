# Demo model kit

Sample 3D models for the Cohors demos: 21 static environment props and one infantry unit. They are demo
content, not part of the `addons/cohors` package.

## License

**CC0 1.0 Universal** (public domain dedication),
<https://creativecommons.org/publicdomain/zero/1.0/>. To the extent possible under law, Ricardo Lüders has
waived all copyright and related or neighbouring rights to the models in this folder. You may copy, modify
and use them, commercially or not, without asking and without attribution.

This applies only to the files in `godot/demo/common/assets/models/`. The rest of the repository keeps its
own license (`LICENSE`, MIT).

## Origin

The models were made in Blender for an earlier RTS prototype by the same author and copied here unchanged.
The prototype's concept art, faction units and buildings are **not** included.

## Conventions

- Godot units are metres. Y is up, forward is -Z, the origin is on the ground, and the root scale is 1.
- Each `.glb` embeds its textures (metal, paint, normal and roughness maps), so it stands alone.
- The models have no collision shapes, scripts or lights. Add collision in the scene that uses them, and
  block navigation with the navigation layer, not with the mesh.
- `infantry.glb` is a static mesh: it has no rig or animations.

## Contents

Dimensions are width × depth × height, in metres.

| File | Subject | Size (m) | Triangles |
|---|---|---|---|
| `environment/barrel.glb` | Industrial drum | 0.8 × 0.8 × 1.0 | 2,800 |
| `environment/barrier.glb` | Concrete barrier | 3.0 × 1.0 × 1.1 | 890 |
| `environment/boulder_cluster.glb` | Boulder cluster | 4.2 × 3.5 × 2.4 | 1,040 |
| `environment/crate.glb` | Cargo crate | 1.5 × 1.2 × 1.4 | 2,852 |
| `environment/crimson_scrub.glb` | Crimson scrub | 1.7 × 1.4 × 1.9 | 1,512 |
| `environment/crystal_debris.glb` | Loose crystal shards | 2.7 × 2.7 × 0.4 | 2,110 |
| `environment/crystal_large.glb` | Large crystal deposit | 4.6 × 5.0 × 5.4 | 3,792 |
| `environment/crystal_medium.glb` | Medium crystal deposit | 3.0 × 3.3 × 3.6 | 3,792 |
| `environment/crystal_small.glb` | Small crystal deposit | 1.8 × 2.0 × 2.0 | 3,792 |
| `environment/dead_tree.glb` | Dead tree | 5.4 × 4.9 × 6.4 | 1,296 |
| `environment/debris.glb` | Debris cluster | 3.3 × 3.6 × 0.4 | 4,068 |
| `environment/dry_bush.glb` | Dry bush | 1.1 × 0.9 × 1.3 | 1,512 |
| `environment/fallen_log.glb` | Fallen log | 4.0 × 1.0 × 1.1 | 3,704 |
| `environment/fence.glb` | Perimeter fence | 6.4 × 0.4 × 2.5 | 11,656 |
| `environment/grass.glb` | Sparse grass tuft | 1.6 × 1.5 × 0.7 | 285 |
| `environment/rock_formation.glb` | Rock formation | 6.0 × 6.0 × 6.0 | 2,080 |
| `environment/rock_medium.glb` | Medium rock | 2.3 × 1.8 × 1.5 | 80 |
| `environment/rock_small.glb` | Small rock | 0.8 × 0.6 × 0.5 | 80 |
| `environment/watchtower.glb` | Watchtower | 2.9 × 2.9 × 6.1 | 8,472 |
| `environment/wreckage.glb` | Engine wreckage | 3.6 × 4.0 × 2.6 | 6,554 |
| `environment/wreck_vehicle.glb` | Wrecked vehicle | 3.9 × 4.4 × 1.8 | 6,324 |
| `units/infantry.glb` | Rifleman | 0.8 × 1.3 × 1.8 | 24,992 |

Total size is about 9.4 MB. Before adding more models, mind that every binary stays in the git history for
good: prefer small props, and decimate anything over ~2 MB.
