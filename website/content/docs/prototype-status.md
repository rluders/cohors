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
| `RTSController` | `core/rts_controller.gd` | rewired in M1-11: follows the selection and order channels, keeps no global state; the `Signals` autoload and the demo controller are deleted, and CI rejects `call_group` and `Signals.` | — |
| Entities | `entities/*.gd` | identity (M1-03) and typed component lookup (M1-06) are replaced; behaviour is still prototype | M3, M6 |
| Selection | `features/selection/` | replaced by ID-based selection (M1-08); spatial queries still per entity | M4-06 |
| Commands | `features/command/` | replaced by the command queue and validator (M1-09); execution still per Node | M4-01, M4-06 |
| Movement | `entities/unit_entity.gd`, demo `MoveState` | replaced: one `MovementSystem` moves every unit with no `NavigationAgent` (M3-02); the demo `MoveState` only starts, stops, and observes orders (M3-08) | — |
| Combat | `features/combat/` | invalid range check, `damageable_comonent` typo means projectiles deal no damage, destruction can emit twice | M6-01, M6-02, M6-03 |
| Resources | `features/resource/` | — | M6-04 |
| Construction queue | `features/construction/` | no per-item duration | M6-05 |
| Vision and minimap | `features/vision/` | two 2D nodes and one 3D shape per revealing unit; minimap circle per unit | M5-03, M5-04 |
| State machine | `features/state_machine/` | no transition parameters ([#21](https://github.com/rluders/cohors/issues/21)) | decision pending before M3-08 |
| Camera | `features/camera/` | 2D `CameraController2D` added (M1-10); the 3D rig is still prototype | — |

Prototype bugs are not fixed in place; they are closed by the replacing task.
