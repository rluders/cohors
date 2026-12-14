# Cohors Repository Structure

Cohors is a monorepo with three workspaces: the Godot framework addon, the demo scenes, and the
documentation website. Planning and contributor material lives in `docs/`.

## Current tree

```text
cohors/
├── addons/rts_framework/     # Framework addon (GDScript prototype, being replaced)
│   ├── core/                 # base component/manager, RTSController, Raycaster and Signals autoloads
│   ├── entities/             # BaseEntity, UnitEntity, BuildingEntity, ResourceEntity
│   ├── features/             # camera, combat, command, construction, resource,
│   │                         # selection, state_machine, vision
│   ├── plugin.cfg
│   └── plugin.gd             # registration currently commented out (M0-07)
├── demo/                     # prototype 3D scene (game.tscn) and its units, scripts, materials
├── website/                  # Next.js + Fumadocs site; published docs in content/docs/
├── docs/                     # internal docs: this file, README.md (map), planning/
├── .agents/skills/           # repeatable agent procedures
├── .github/                  # workflows (godot-ci.yml, website-pages.yml), scripts/ (CI toolchain), instructions
├── project.godot             # root Godot project: addon + demo, pinned to 4.8
└── export_presets.cfg        # Windows and Linux presets
```

## Target tree

Directories appear when the task that needs them lands (task in parentheses). Nothing here should be
created ahead of its task.

```text
cohors/
├── RTSFramework.csproj                     # (M0-02)
├── addons/rts_framework/
│   ├── core/  spatial/ input/ events/ modules/   # (M0-08, M0-10, M1-04, M1-05)
│   ├── entities/
│   ├── features/<module>/                  # navigation, movement, formation, combat, vision,
│   │                                       # resource, construction, simulation, presentation/{2d,3d}
│   ├── dotnet/<Module>/                    # C# per-module sources (M0-02 onward, ADR-024)
│   ├── debug/  editor/                     # (M2-11, M5-05, M7-01, M7-02)
├── native/rts_core/ native/godot_extension/ # C++20 core and GDExtension adapter (M2-08)
├── tests/{gdscript,csharp,data,fixtures}/  # (M0-04)
├── benchmarks/                             # harness and workload scenes (M0-05, M0.5-01)
├── demo/
│   ├── launcher.tscn                       # lists feature scenes (M0-11)
│   ├── common/                             # shared rig, units, materials (M0-11)
│   └── <feature>/                          # <feature>_2d.tscn, <feature>_3d.tscn, README.md
├── website/
└── docs/
```

Demos are technical feature scenes, not games; the folder list and owning tasks are in
[planning/execution/SEQUENCE.md §Demos](planning/execution/SEQUENCE.md).

## Workspace rules

- **Addon** — reusable behaviour only. No demo content, no website code.
- **Demo** — one folder per feature, 2D and 3D scenes sharing scripts, a README, and a headless smoke
  test. Benchmarks are not demos.
- **Website** — user documentation for the behaviour on `main`; run `npm ci`, `npm run typecheck`,
  `npm run build` from `website/`.
- **docs/** — internal plans and decisions; see [README.md](README.md) for which page owns what.
- Framework, demos, and website version together (one repository version, starting at `0.1.0`).

## Validation by path

| Change area | Checks |
|---|---|
| `website/**` | npm ci, typecheck, build |
| `addons/**`, `demo/**`, `project.godot` | .NET build, headless import, desktop exports (M0-03, see [ci.md](ci.md)); tests and demo boot from M0-04 |
| `native/**` | CMake build, Catch2, extension load, equivalence tests (from M2-08) |
| `benchmarks/**` | benchmark smoke run (from M0-05) |
| shared root files, `docs/**` | all checks whose inputs changed; link check once added |

Do not commit `.godot/`, build outputs, `bin/`/`obj/`, native binaries, or website build output.
