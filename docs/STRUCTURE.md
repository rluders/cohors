# Cohors Repository Structure

Cohors is a monorepo. **Only `godot/` is a Godot project** (ADR-024): the framework addon, the demo
scenes, tests, and benchmarks live there. The documentation website, internal docs, native sources, and
tooling live beside it, so the editor never imports them and users never receive them. The shipped
framework is the single folder `godot/addons/cohors/`.

Godot paths in docs and plans (`addons/`, `demo/`, `tests/`, `benchmarks/`) are relative to `godot/`.

## Current tree

```text
cohors/
├── godot/                        # the Godot project (development host, not shipped)
│   ├── project.godot             # pinned to 4.8 .NET
│   ├── Cohors.csproj/.sln  # C# assembly Cohors (net10.0)
│   ├── export_presets.cfg        # Windows and Linux presets; exports go to godot/build/
│   ├── addons/cohors/            # the framework addon, the only part that ships
│   │   ├── core/                 # identity, events, modules, base component/manager, RTSController
│   │   │   ├── events/  modules/ # EventChannel, GameEvent(s); ModuleSpec, ModuleRegistry
│   │   │   └── spatial/          # spatial adapters (C-03) and the picking seam
│   │   ├── entities/             # BaseEntity, UnitEntity(2D), BuildingEntity(2D), ResourceEntity(2D)
│   │   ├── features/             # one folder per module, GDScript side:
│   │   │                         # authoring, camera, catalog, combat, command, construction, formation, match,
│   │   │                         # movement, navigation, presentation/{2d,3d}, resource, selection, settings, simulation,
│   │   │                         # state_machine, vision
│   │   ├── dotnet/<Module>/      # C# side per module: Attributes, Combat, Construction, Core, Economy, Environment,
│   │   │                         # Formation, Gameplay, Logistics, Movement, Navigation, Presentation, Production,
│   │   │                         # Requirements, Simulation, Spatial, Tasks, Teams, Unlocks, Upgrades, Vision
│   │   ├── editor/  debug/       # editor modules, validation, project setup, script and scene templates, debug dock, viewport gizmos; navigation overlays; dev console
│   │   ├── ui/                   # HUD kit (#401): HudContext, widgets (resource_bar/, selection_panel/, control_group_bar/, production_queue/, minimap_frame/), the neutral theme/
│   │   ├── icons/                # editor icons of the public nodes and Resources (style, licence: README.md)
│   │   ├── native/               # the built GDExtension (not committed; tools/ci/build-native.sh)
│   │   ├── plugin.cfg  plugin.gd # plugin entry
│   │   └── plugin_types.gd       # the only list of public node and Resource types (C-21, #394)
│   ├── demo/
│   │   ├── launcher.tscn         # main scene: cards in pages for the demos it discovers from <feature>/demo_entry.tres
│   │   ├── common/               # shared units, scripts, materials, genre view, launcher code
│   │   │   ├── assets/models/    # CC0 demo model kit: environment props and an infantry unit (README.md)
│   │   │   ├── dressing/         # DemoModels (kit paths, unit and crystal visuals), DemoDressing3D (prop scatter)
│   │   │   ├── launcher/         # DemoEntry, DemoCatalog, the cards, thumbnails and details panel (#489)
│   │   │   ├── shell/            # the DemoShell autoload: in-demo menu, pause, Back to demos (#489)
│   │   │   ├── settings/         # DemoSettings (video presets over CohorsSettings) and the Settings screen
│   │   │   └── theme/            # demo_theme.tres for the launcher, menus and settings; DemoGlyphs icons
│   │   └── <feature>/            # area_scatter, base_builder, combat, construction, control_points, cover,
│   │                             # cover_positions, crowd, domains, formation, harvesting, hud, line_of_fire, movement, multimesh, navigation, path_scatter,
│   │                             # presentation, projectiles, sandbox, simulation, squads, suppression, teams, vision
│   ├── addons/gdUnit4/           # GDScript test runner (test dependency, not shipped)
│   ├── tests/{gdscript,csharp,editor,data,fixtures}/   # see docs/testing.md; test_tutorials.gd runs the tutorials
│   ├── benchmarks/               # harness, runner, report schema, scenarios; see docs/benchmarks.md
│   └── script_templates/
├── native/                       # C++20 core (rts_core, no Godot types) and the GDExtension adapter
├── website/                      # Next.js + Fumadocs site; published docs in content/docs/
│   └── content/docs/             # getting started, tutorials/, architecture/, systems/, reference/ (API)
├── docs/                         # internal docs: map (README.md), this file, per-module notes, planning/
│   └── tutorials/                # contributor-facing demo notes (genre-demos.md)
├── tools/ci/                     # toolchain setup, import, test, export, native build, check-docs.py
├── tools/demo/                   # capture-thumbnails.sh: demo launcher thumbnails (local, needs a display)
├── tools/planning/               # check-sequence.sh: SEQUENCE.md status vs GitHub issues (local, needs gh)
├── tools/repro/                  # engine-bug reproductions (csharp-cached-resource.gd, #497)
├── CHANGELOG.md                  # versioning policy and release notes
├── .agents/skills/               # repeatable agent procedures
└── .github/                      # workflows (godot-ci.yml, website-pages.yml, release.yml and dev-build.yml sharing build-release.yml), instructions
```

## Target tree

Directories appear when the task that needs them lands (task in parentheses). Nothing here should be
created ahead of its task.

```text
cohors/
├── godot/
│   ├── project.godot  Cohors.csproj  Cohors.sln  export_presets.cfg
│   ├── addons/cohors/                      # the only shipped artifact
│   │   ├── core/  spatial/ input/ events/ modules/   # (M0-08, M0-10, M1-04, M1-05)
│   │   ├── entities/
│   │   ├── features/<module>/              # navigation, movement, formation, combat, vision,
│   │   │                                   # resource, construction, simulation, presentation/{2d,3d}
│   │   ├── dotnet/<Module>/                # C# per-module sources (M0-02 onward, ADR-024)
│   │   ├── debug/  editor/                 # (M2-11, M5-05, M7-01, M7-02, #403)
│   │   └── bin/                            # native binaries, built, not committed (M2-08)
│   ├── tests/{gdscript,csharp,data,fixtures}/  # (M0-04)
│   ├── benchmarks/                         # harness and workload scenes (M0-05, M0.5-01)
│   └── demo/
│       ├── launcher.tscn                   # lists feature scenes (M0-11)
│       ├── common/                         # shared rig, units, materials (M0-11)
│       └── <feature>/                      # <feature>_2d.tscn, <feature>_3d.tscn, README.md
├── native/rts_core/ native/godot_extension/  # C++20 core and GDExtension adapter (M2-08)
├── website/
├── docs/
└── tools/
```

Demos are technical feature scenes, not games; the folder list and owning tasks are in
[planning/execution/SEQUENCE.md §Demos](planning/execution/SEQUENCE.md).

## Workspace rules

- **Godot project (`godot/`)** — only Godot content. Never add website, docs, or tooling files here.
- **Addon** — reusable behaviour only. No demo content, no website code. Everything it needs at
  runtime lives inside `addons/cohors/`; releases ship that folder alone (ADR-024).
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
| `godot/**`, `tools/ci/**` | .NET build, headless import, GDScript and C# tests, desktop exports (see [ci.md](ci.md), [testing.md](testing.md)); demo boot from M0-11 |
| `native/**` | CMake build, Catch2, extension load, equivalence tests (from M2-08) |
| `godot/benchmarks/**` | benchmark harness tests and the CI smoke run (see [benchmarks.md](benchmarks.md)) |
| shared root files, `docs/**`, `CHANGELOG.md` | all checks whose inputs changed; `python3 tools/ci/check-docs.py` (API reference coverage, links and pt-br twins) |
| `website/content/docs/tutorials/**` | `tests/gdscript/test_tutorials.gd` runs every `gdscript title="..."` block in 2D and 3D |

Do not commit `.godot/`, build outputs, `bin/`/`obj/`, native binaries, or website build output.
