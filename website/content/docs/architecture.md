---
title: Architecture
description: The design Cohors is being built toward.
---

This page describes the target design. Parts that do not exist yet are marked with the milestone that
delivers them (see the [Roadmap](./roadmap)).

## Modules, not a monolith

Cohors is a set of optional modules: navigation, movement, formations, combat, vision, economy,
production, squads, and abilities. A game enables only the modules it needs. Each module declares its
inputs (commands and events it consumes), outputs (signals and events it emits), dependencies, and
swappable backends, and a module registry validates the combination in the editor (M1).

## Entities and identity

Every entity — a hero built from Nodes or one of thousands of simulated soldiers — has an `EntityId`
(index plus generation). Selection, commands, vision, and the minimap address entities by ID and
spatial queries, never by scanning scene groups (M1, M4).

- **Node entities** suit heroes, buildings, and units with complex behaviour.
- **Simulated entities** suit large homogeneous populations; they live in a fixed-tick
  `SimulationWorld` and are drawn from snapshots, for example with MultiMesh (M4).

## Commands and events

Input creates a `Command` (type, team, recipient IDs, target). A validator accepts or rejects it, and
accepted commands run from an ordered queue (M1). Modules talk through `EventChannel` resources wired
in the inspector, so they never reference each other directly. High-volume simulation data is
batched; nothing emits one signal per unit per frame.

## Navigation, movement, and simulation

- Navigation answers *where to go*: a chunked grid baked from your level's collision or navmesh, A*
  for individual paths, flow fields for groups, and the Godot navmesh as an alternative backend (M2).
- Movement answers *how to get there*: steering, separation, avoidance, and formations (M3).
- The simulation runs at a fixed 30 Hz by default and is separate from rendering (M4).

## 2D and 3D

The simulation works on a 2D plane with optional height. Spatial and presentation adapters connect it
to `Node2D` or `Node3D`, so the same gameplay code drives a 2D or a 3D game. The spatial adapter
(`SpatialAdapter2D`, `SpatialAdapter3D`) is the first of them: positions and facing are read and written
on the simulation plane, and a 3D node keeps its own height. Every feature ships with a
2D and a 3D demo scene.

## Three language tiers

| Tier | Used for |
|---|---|
| GDScript | editor tools, input, cameras, scene glue, demos |
| C# | gameplay rules: damage, targeting, production, economy, squads, command validation |
| C++ (GDExtension) | the heavy kernels: grid queries, A*/Dijkstra, flow fields, spatial hash, steering and batch movement, grid vision |

Calls between tiers are batched. You use every module the same way from GDScript or C#.

## Scale

The goal is experimental scenarios with 5,000–10,000 units. This is a target measured with published
benchmarks, not a guarantee; results depend on your unit workload and hardware.
