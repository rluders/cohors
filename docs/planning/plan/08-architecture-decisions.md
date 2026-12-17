# 08 — Architectural Decisions (ADRs)

Status key: **Accepted** means decided; **Provisional** means decided now but to be re-checked against a named benchmark.
Decisions from 2026-12-11 come from the project owner. Where the owner delegated a choice, the reasoning is given. Details are in `09-language-tiers-and-extensibility.md`.

## ADR-001 — Three-tier language architecture (Accepted, revised)
GDScript for low-impact logic and editor glue, C# for medium-cost gameplay logic, C++20 for high-cost systems and mass computation. The classification rules are in 09 §1, and the budgets that govern tier changes are in `10-performance-budgets.md`.
*Why:* it matches workload cost to the tier rules in ADR-026. C# gives static typing and good performance for gameplay rules without the C++ build chain; C++ is reserved for work expected to dominate the tick.
*Consequence:* the framework requires the .NET build of Godot. Browser and mobile are out of scope; consoles require the engine's console export path and per-console .NET/GDExtension validation. The required C++ kernels are listed in ADR-026; an interim C# implementation is only for validating the data model and API.

## ADR-002 — GDExtension for native code (Accepted)
Use GDExtension with godot-cpp. Use a custom engine module only with a concrete requirement that GDExtension can't meet.

## ADR-003 — Independent native core (Accepted)
The C++ domain library has no Godot types, including math types. It uses its own `Vec2`/`Vec3` and containers; godot-cpp headers stay in the GDExtension adapter. The adapter converts types, exposed as Godot classes so C# and GDScript use the same API.

## ADR-004 — Node-based and data-oriented entities (Accepted)
Nodes for heroes, buildings, and special units; data-oriented storage for large homogeneous populations. Both are addressed by `EntityId` (ADR-016).

## ADR-005 — Hybrid navigation (Accepted)
Individual paths (A*) and group navigation (flow fields), with the algorithm chosen per workload.

## ADR-006 — Flow fields for groups (Accepted)
Used when agents share a compatible destination and navigation profile.

## ADR-007 — Spatial hash for neighbour queries (Provisional)
Uniform grid hash by default. Compare against a loose quadtree with clustered distributions in the M3 benchmarks (execution M3-03/M3-04).

## ADR-008 — Fixed simulation tick (Provisional)
30 Hz by default, configurable, with interpolated rendering. A fixed tick does not imply determinism (see ADR-020).

## ADR-009 — Batch API across tiers (Accepted)
Cross C++, C#, and GDScript boundaries with packed arrays or buffers, never once per entity per frame.

## ADR-010 — Multithreading (Provisional)
Start with a single-threaded, staged tick pipeline. Add a C++ job system only after the M4-08 measurement, with data ownership defined per stage. Workers never touch the SceneTree.
*Why:* threading before the data model is fixed causes races and rework.

## ADR-011 — Simulation and rendering separation (Accepted)
The simulation produces snapshots, and presentation adapters render them (Nodes, or MultiMesh for crowds).

## ADR-012 — Modules with reactive in/outs (Accepted, revised)
Each module declares its inputs (commands and events), outputs (signals and events), dependencies, and backends. Modules are optional and can ship as third-party addons (09 §3). Extensibility is tested against the genre references in 09 §4.

## ADR-013 — Editor-first workflow (Accepted)
Configure through custom nodes, inspector exports, Resource definitions, signals, and `EventChannel` resources. Debug overlays and gizmos are part of the product. A custom graph editor is optional and comes later (09 §2).

## ADR-014 — 2D and 3D support (Accepted, revised)
2D and 3D are supported from day 0. The simulation runs on a 2D navigation plane with optional height. Presentation and spatial adapters exist for both `Node2D` and `Node3D` (09 §5). The 3D and 2D adapters and demos are built together in M0/M1, not later. The existing 3D prototype is a reference for behaviour, not code to preserve (ADR-027).

## ADR-015 — Godot version policy (Accepted)
Pin **Godot 4.8-stable .NET (4.8.0)**, released 2026-12-10. The matching MSBuild SDK is
`Godot.NET.Sdk 4.8.0`; Godot 4.8 requires the **.NET 10 SDK or later**. Use the .NET editor build
and the matching .NET export templates, not the standard editor/templates.

Verified official release artifacts (SHA-256 from the `godotengine/godot-builds` 4.8-stable release):

| Artifact | SHA-256 |
|---|---|
| `Godot_v4.8-stable_mono_linux_x86_64.zip` | `f470bda737ca82c46049b8a94886f56242652b3d65e3dae40606a34a53d60324` |
| `Godot_v4.8-stable_mono_win64.zip` | `b541d52f0da14d4e568d1bea2a60f3d3d35fd3598d9ccf18c831ba5b276dadf6` |
| `Godot_v4.8-stable_mono_macos.arm64.zip` | `71418f020fb7e90fdf87c8ff5c2dc9c260b650bde52fada4ba55d191cb9e6f22` |
| `Godot_v4.8-stable_mono_macos.x86_64.zip` | `f3f4ef15a630ca09ab8fb10d33aa962e157e7a0db3b4ee4ed3131322905ea635` |
| `Godot_v4.8-stable_mono_export_templates.tpz` | `f2c760514f465d963bd50a213e3f13c8eac1dd225cd2ed1985f854e80ff79cfd` |

Sources: [Godot 4.8 stable release](https://github.com/godotengine/godot-builds/releases/tag/4.8-stable),
[Godot.NET.Sdk 4.8.0](https://www.nuget.org/packages/Godot.NET.Sdk/4.8.0), and
[Godot C# requirements](https://docs.godotengine.org/en/4.8/tutorials/scripting/c_sharp/c_sharp_basics.html).

`project.godot` was upgraded in M0-01 (PR #124, done). The CI image/toolchain is upgraded in M0-03
after the C# project exists in M0-02. Support one Godot minor version at a time and move deliberately.

*Amended 2026-12-14 (M2-08):* from v10, godot-cpp is versioned independently of Godot, and one
release targets any Godot from 4.3 through its `api_version` option. There is no `godot-4.8-stable`
tag. The native code pins **godot-cpp `10.0.1-stable`** (tarball SHA-256
`c9add3f7bc69b3f893071a30179553e59b3f150c5c589a925830ee36c2daa239`) built with
**`api_version` 4.8**, its bundled `extension_api-4-8.json`, and `compatibility_minimum = "4.8"` in
the `.gdextension`. That targets exactly the pinned engine, so no minor versions are mixed. Moving the
engine means moving `api_version` and the minimum together, in `native/CMakeLists.txt` and here.

## ADR-016 — Entity identity (Accepted)
Every entity, whether Node-based or data-oriented, has an `EntityId` (index plus generation). Selection, commands, vision, and the minimap use IDs and spatial queries, not group scans or `call_group`.
*Why:* this is the only way both entity kinds can share gameplay systems.

## ADR-017 — Primary navigation representation (Accepted, delegated)
A **grid** (chunked) is the primary representation for mass and group navigation and for vision. **Godot navmesh** stays as a backend for Node units and small populations. The grid is baked in the editor from collision and navmesh geometry, and updated per chunk when obstacles such as buildings change.
*Why:* flow fields and grid vision need a grid. The navmesh already works for the current units and is cheap to keep.

## ADR-018 — Data layout (Provisional, delegated)
Structure-of-arrays in the C++ core. Re-check against array-of-structures-of-arrays only if the M4 profiling shows cache misses.

## ADR-019 — Snapshot format (Accepted, delegated)
Double-buffered packed arrays per field (positions, rotations, states, and so on) plus a dirty-ID list. Presentation reads the previous buffer while the simulation writes the next one.

## ADR-020 — Multiplayer (Accepted)
**Out of scope for now, kept open.** Serialisable commands, a simulation independent of the SceneTree, seedable RNG, and stable IDs are required anyway. Lockstep determinism (fixed-point, strict ordering) is not.

## ADR-021 — Testing (Accepted, delegated)
**GdUnit4** for GDScript and C#. It supports both languages and runs headless in CI. **Catch2** for the C++ core. Check that GdUnit4 supports 4.8 in M0.
Verified in M0-04 on Godot 4.8-stable .NET: GdUnit4 **6.2.3** (vendored addon) for GDScript; GdUnit4Net `gdUnit4.test.adapter` **3.2.0** with `gdUnit4.api` **5.1.0-rc7** (pre-release; the first line that targets `net10.0`) under `dotnet test` for C#. See `docs/testing.md`.

## ADR-022 — Platforms and distribution (Accepted, revised)
Targets are desktop (Windows, Linux, macOS) and consoles. Browser and mobile are explicitly out of scope. Desktop is the primary development and CI target; console support depends on Godot's console export path and on per-console .NET/GDExtension support, which must be validated before a console is committed. Prebuilt GDExtension binaries ship per supported platform; console packaging follows the engine and vendor path.

*Console validation (M7-05, 2026-12-17):* **deferred.** No console dev kit, vendor SDK, or export path was available, so no console export was validated, and no console is promised. The exact requirements to reach "experimental" are in the [scale report](../../performance/scale/README.md#console-decision). Desktop remains the supported target.

## ADR-023 — Versioning and public API (Accepted, delegated)
SemVer, with `0.x` until 1.0, where breaking changes are allowed in minor versions but listed in the changelog. Public surface: documented nodes, Resources, signals, `EventChannel`s, and module registry APIs. Everything else is internal.
The changelog and the public-surface promise start with the first tagged release, `0.1.0` (execution M7-04). Before that release nothing is public; see ADR-027.

## ADR-024 — Repository layout and distribution (Accepted, amended in M0-12)
The repository is a monorepo, but **only `godot/` is a Godot project**. It holds `project.godot`, the C#
project and solution, export presets, the addon, the demo, tests, and benchmarks. `website/`, `docs/`,
`native/` sources, and `tools/` sit beside it, so the editor never imports them and they never reach a
user's project. Godot paths in plans (`addons/`, `demo/`, `tests/`, `benchmarks/`) are relative to
`godot/`.

The shipped framework is exactly one folder, `godot/addons/cohors/`. Releases are built from that folder
alone (release tag plus package, M7); `.gitattributes` `export-ignore` keeps the website, docs, and
tooling out of source archives. Nothing the addon needs at runtime may live outside it.

Inside the addon, extend `addons/cohors/features/<module>/` rather than adding parallel `components/` and
`systems/` trees. C# modules go in `addons/cohors/dotnet/<module>/`. Native sources go in `native/` (core
and extension) and build their binaries into `addons/cohors/bin/` (not committed). Validate the
multi-assembly C# build and export path in M0.
*Why (amendment):* with the project at the repository root, the editor imported `website/` and exports
packed `website/node_modules` JSON; anyone adding the repository to a game got the website and docs too.

## ADR-025 — License (Accepted, delegated)
Keep MIT, as in the existing `LICENSE` files. Third-party code must be MIT-compatible.

## ADR-026 — Performance budgets and tier promotion (Accepted)
Acceptable metrics are explicit and versioned in `10-performance-budgets.md`. The **required C++ kernels** are exactly: grid/navigation queries, A* and Dijkstra, flow fields, the spatial hash, steering/avoidance with batch movement integration, and grid vision. This list is the single source for "known heavy systems" everywhere in the plan. The `SimulationWorld` tick orchestration and entity storage are *not* on the list: they start in C# and move only if M4-08 measures a budget miss. Their C# or GDScript implementation is an interim that validates the data model and API, not a demotion candidate. For other systems, tier assignment is provisional until measured: promotion requires a measured budget miss attributable to the system, and demotion is allowed when a cheaper tier meets the budget.
*Why:* profiling decides where code lives, and every migration has a before/after benchmark and an equivalence test.
*Consequence:* M0.5 records the approved values; every later milestone reports against them.

## ADR-027 — Pre-release replacement policy (Accepted, 2026-12-14)
Cohors has no release and no external users. Until `0.1.0` is tagged (execution M7-04):
- **Replace, do not shim.** A task that introduces a replacement deletes the code, scenes, docs, and
  autoloads it replaces in the same PR. No deprecated aliases, compatibility accessors, feature flags
  that restore legacy behaviour, or deprecation warnings.
- **Transitional wiring is internal and short-lived.** When one-task-per-PR forces an intermediate
  state, the intermediate wiring is private, is named in the task's agent notes, and is removed by a
  named task in the same milestone.
- **Comparisons use recorded evidence, not live legacy paths.** Before/after comparisons use the M0.5
  baseline report and committed benchmark reports, not a toggle back to the old code.
- **Demos and docs move with the code.** The PR that changes a behaviour updates the 2D/3D demos and
  the published docs (`website/content/docs/`) in the same PR. Legacy documentation is deleted, not
  bannered.
- **Legacy prototype fixes are not scheduled.** Bugs in prototype code that a planned task replaces
  are closed against that task instead of being fixed in place.
*Why:* compatibility layers for a prototype with no users cost review time, double the test surface,
and keep obsolete designs alive. ADR-023 applies from `0.1.0` onward.
*Supersedes:* the former execution rule "Deprecate, do not delete", the compatibility-accessor and
legacy-flag clauses in M0-10, M1-03, M1-06, M1-08, M1-11, M3-02, M3-08, M3-09, M5-03, M5-05, M6-01,
M6-02, M6-04, and M6-05, and the M0-06 banner requirement.

## ADR-028 — Tick and storage tier: keep C#, wire the existing C++ kernels (Accepted, 2026-12-17)
**Decision (M4-08).** The `SimulationWorld` tick orchestration, command handling, SoA entity storage, integration, and snapshot buffers **stay in C#**. No stage of the tick loop or of storage moves to C++. The measured misses are two stages that ADR-026 already requires in C++: steering/avoidance neighbour search and path planning (navigation intent). `SimulationWorld` still runs the C# interim brute-force neighbour loop and the C# A*; the follow-up wires it to the existing kernels (spatial hash M3-04, steering M3-05, A* M2-09). This is not a promotion of the tick loop.
**Evidence.** [docs/performance/tick-tier](../../performance/tick-tier/README.md), `simulation_tick` at commit `a66beb0` plus the scenario this change adds, on the shared 6-vCPU build VM, headless, Debug C# (**not** the reference hardware, so no budget verdict). Tick p95 is 120.4 / 291.1 / 1,287.0 ms at 1k / 2k / 5k units against 8 / 16.6 / 33.3 ms. Steering is 42.5 / 171.2 / 1,067.5 ms (share budget 1.6 / 3.3 / 6.7 ms) and grows with n²; navigation intent is 78.7 / 129.6 / 232.2 ms (share budget 2.8 / 5.8 / 11.7 ms). Commands, SoA integration, post-step, snapshot write, and the MultiMesh CPU copy total under 5 ms at 5k and pass their shares: commands 0.01 ms, integration 0.2 ms (`entity_storage`) to 3.1 ms (world), snapshot write 0.83 ms, MultiMesh copy 0.83 ms (3D, dummy renderer).
**Follow-up.** One issue: make `SimulationWorld` use the spatial index and the native steering kernels for neighbours, and the native grid search for intent, measured with `simulation_tick` before and after; target: each stage within its plan/10 share at 1k/2k/5k on the reference hardware. It does not implement a C++ tick loop.
**Fallback and rollback.** The C# paths stay the reference implementations and the equivalence oracle (ADR-026: every migration has an equivalence test). The follow-up keeps the world's navigation and steering behind their existing C# interfaces and falls back to the C# implementation when the extension is not loaded. If a native stage regresses or fails equivalence, revert that stage's wiring alone; storage, snapshots, and presentation are untouched. If a Release run on the reference hardware shows a storage, command, snapshot, or integration stage over its share, reopen this ADR for that stage only; the C# `EntityStorage` and `SnapshotBuffer` batch APIs (ADR-009) already cross a native boundary once per batch, so a C++ backend can replace them without an API change.
**Follow-up done (#191).** `SimulationWorld` finds neighbours through its spatial index and runs injected steering and path kernels (the C++ ones when the extension is loaded, the C# ones otherwise). Tick p95 on the same VM: 10.8 / 17.8 / 35.3 ms native (85.9 / 141.3 / 266.5 ms with the C# code and the index) against 8 / 16.6 / 33.3 ms: a 1.35× / 1.07× / 1.06× miss remains in Debug on the VM, to be judged on the reference hardware. See the evidence page.
**Open until the owner runs the reference-hardware runs** listed in the evidence page: the misses above are measured here and the margins are not final. The decision (no tick-loop move; wire the existing kernels) does not depend on them, because the miss is 15–39× and its cause is algorithmic.

## Open decisions
None blocking. ADRs marked Provisional are re-checked at the benchmark named in each, and the values in `10-performance-budgets.md` are confirmed at M0.5.
