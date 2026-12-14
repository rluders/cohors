# 02 — Target Architecture

> Updated 2026-12-11: three language tiers (09 §1), 2D and 3D from day 0 (ADR-014), and the directory layout from ADR-024. The tree below is the reference layout.

## Conceptual layers

### 1. Game Integration — GDScript (light tier) and C# (medium tier)
Integration with the game and Godot; gameplay rules live in C#:
- controllers;
- selection and input;
- commands;
- Node-based entities;
- gameplay components;
- system registration and configuration;
- high-level public API.

### 2. RTS Systems
Domain systems:
- Navigation;
- Movement;
- Formation;
- Combat;
- Vision;
- Resource/Logistics;
- Construction/Production;
- Simulation.

Modules should be independent wherever practical and selectable according to each game's needs.

### 3. Native Core — C++20
Performance-critical paths and batch processing. The required C++ kernels (ADR-026) each start as a
C# interim that validates the API and data model, then port to C++ in the same milestone once the
native scaffold (M2-08) exists:
- grid and navigation queries;
- A* and Dijkstra (C# interim M2-06 → C++ M2-09);
- flow fields (C# interim M2-07 → C++ M2-10);
- spatial hash (C# interim M3-03 → C++ M3-04);
- steering/avoidance and batch movement integration (C# M3-01 → C++ M3-05);
- grid vision (C# interim M5-01 → C++ M5-02).

Not on the required list: the `SimulationWorld` tick and storage (C#, re-decided by M4-08) and a
scheduler/job system (ADR-010, only after measurement).

The core should be a C++ library independent of Godot wherever feasible. GDExtension is an adapter, not the entire domain layer.

### 4. Godot Engine Services
- SceneTree and Nodes;
- rendering;
- physics;
- audio;
- animation;
- resources;
- input and editor.

## Node-based and data-oriented coexistence

Do not convert every object into a data-oriented entity.

- Nodes: special units, heroes, interactive buildings, complex-behavior entities, and scene integration.
- Data-oriented: large homogeneous populations with frequent updates.
- Presentation: visual representation decoupled from simulation, with adapters for `Node2D` and `Node3D` from day 0 (ADR-014).

Choose by entity profile/backend rather than enforcing one global rule.

## API boundary

Prefer batch operations between tiers (GDScript, C#, C++):
- create a batch of units;
- submit a batch of commands;
- advance the simulation;
- retrieve a snapshot.

Avoid one cross-tier call per unit per frame.

Conceptual example, not a final contract:

```gdscript
var world = RTSNative.SimulationWorld.new()
world.create_units(unit_batch)
world.submit_commands(command_batch)
world.step(1.0 / 30.0)
var snapshot = world.get_snapshot()
```

## Separation of responsibilities

Navigation answers “where to go.”
Steering calculates desired velocity/direction.
Movement integrates motion.
Avoidance resolves local conflicts.
Formation determines relative positions/slots.
Simulation updates state.
Presentation turns snapshots into Godot visuals.

## Conceptual target structure

This is a reference, not an instruction to create directories immediately:

```text
cohors/
├── addons/rts_framework/
│   ├── plugin.cfg
│   ├── core/
│   ├── entities/
│   ├── features/
│   │   ├── navigation/
│   │   ├── movement/
│   │   ├── formation/
│   │   ├── combat/
│   │   │   └── presentation/
│   │   ├── vision/
│   │   ├── resource/
│   │   ├── construction/
│   │   ├── simulation/
│   │   └── presentation/
│   │       ├── 2d/
│   │       └── 3d/
│   ├── dotnet/
│   │   └── <module>/
│   ├── debug/
│   └── editor/
├── native/
│   ├── rts_core/
│   │   ├── include/
│   │   ├── src/
│   │   └── tests/
│   └── godot_extension/
├── tests/
├── benchmarks/
├── demo/
│   ├── launcher.tscn
│   ├── common/
│   └── <feature>/        # <feature>_2d.tscn, <feature>_3d.tscn, README.md
└── docs/
```

Directories are created by the task that first needs them (see `docs/STRUCTURE.md` for the current tree). Demos are technical feature scenes, not games: `demo/launcher.tscn`, `demo/common/`, and one `demo/<feature>/` folder per feature with a 2D and a 3D scene (see `docs/planning/execution/SEQUENCE.md` §Demos).
