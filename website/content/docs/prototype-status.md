---
title: Prototype status
description: What the current GDScript prototype contains and which milestone replaces each part.
---

The addon on `main` is an early GDScript prototype. It is **replaced, not migrated**: each part is
deleted by the task that introduces its replacement, with no compatibility layer. This page is the
only documentation of prototype behaviour; there is no API reference for it.

| Prototype part | Location | Known issues | Replaced by |
|---|---|---|---|
| Editor plugin | `plugin.gd` | registers no types | M0-07 |
| `Raycaster` autoload | `core/raycaster.gd` | 3D only, hardcoded collision masks | M0-10 |
| `Signals` autoload | `core/signals.gd` | empty | M1-11 |
| `RTSController` | `core/rts_controller.gd`, `demo/common/scripts/rts_controller.gd` | connects `units_selected`/`command_issued`, which are never emitted; the demo subclass skips `super._ready()` | M1-11 |
| Entities | `entities/*.gd` | no stable identity; components found by node name | M1-03, M1-06 |
| Selection | `features/selection/` | scans the `units` group and projects every unit each time | M1-08, M4-06 |
| Commands | `features/command/` | raycasts every frame; dispatches through `team_N_selected` groups | M1-09 |
| Movement | `entities/unit_entity.gd`, demo `MoveState` | one `NavigationAgent3D` per unit; two movement owners; duplicated units may not move ([#48](https://github.com/rluders/cohors/issues/48)) | M3-02, M3-08 |
| Combat | `features/combat/` | invalid range check, `damageable_comonent` typo means projectiles deal no damage, destruction can emit twice | M6-01, M6-02, M6-03 |
| Resources | `features/resource/` | — | M6-04 |
| Construction queue | `features/construction/` | no per-item duration | M6-05 |
| Vision and minimap | `features/vision/` | two 2D nodes and one 3D shape per revealing unit; minimap circle per unit | M5-03, M5-04 |
| State machine | `features/state_machine/` | no transition parameters ([#21](https://github.com/rluders/cohors/issues/21)) | decision pending before M3-08 |
| Camera | `features/camera/` | 3D only | M1-10 (2D camera) |

Prototype bugs are not fixed in place; they are closed by the replacing task.
