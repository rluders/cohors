---
title: Prototype status
description: A record of the early GDScript prototype and which task replaced each part.
---

This page is a record. Early versions of the addon were a GDScript prototype, and it was **replaced, not
migrated**: each part was deleted by the task that introduced its replacement, with no compatibility layer.
Every row below is replaced; the [API reference](./reference/api/index.mdx) documents what ships in `0.1.0`, and the
[migration notes](./reference/migration.mdx) map the old paths.

| Prototype part | Location | Known issues | Replaced by |
|---|---|---|---|
| Editor plugin | `plugin.gd` | registers no types | M0-07 |
| `RTSController` | `core/rts_controller.gd` | rewired in M1-11: follows the selection and order channels, keeps no global state; the `Signals` autoload and the demo controller are deleted, and CI rejects `call_group` and `Signals.` | — |
| Entities | `entities/*.gd` | identity (M1-03) and typed component lookup (M1-06) are replaced; behaviour is still prototype | M3, M6 |
| Selection | `features/selection/` | replaced by ID-based selection (M1-08); spatial queries still per entity | M4-06 |
| Commands | `features/command/` | replaced by the command queue and validator (M1-09); execution still per Node | M4-01, M4-06 |
| Movement | `entities/unit_entity.gd`, demo `MoveState` | replaced: one `MovementSystem` moves every unit with no `NavigationAgent` (M3-02); the demo `MoveState` only starts, stops, and observes orders (M3-08) | — |
| Combat | `features/combat/` | replaced by the C# damage, attack, and projectile modules (M6-01 to M6-03); the host wires projectile hits to `DamageableComponent` with `set_damage_sink`, as the combat and projectile demos do | — |
| Resources | `features/resource/` | replaced by the economy module (M6-04) | — |
| Construction queue | `features/construction/` | replaced by `ProductionComponent` and the production module (M6-05) | — |
| Vision and minimap | `features/vision/` | replaced by the vision backend (M5-01 to M5-05); the per-unit path and its `legacy_vision` flag are removed | — |
| State machine | `features/state_machine/` | kept as a light-tier utility: transition data through `transition_to` and `state_transitioned`, current and previous state names ([#21](https://github.com/rluders/cohors/issues/21)) | — |
| Camera | `features/camera/` | 2D `CameraController2D` added (M1-10); the 3D rig is still prototype | — |

Prototype bugs are not fixed in place; they are closed by the replacing task.
