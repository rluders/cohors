# M0 — Foundation and Guardrails — Execution Plan

Goal: a pinned, testable, CI-enforced baseline with 2D and 3D demo skeletons.

Exit criteria: the pinned .NET editor opens the project; `dotnet build` succeeds in CI; the project
imports headless; the test runner executes; Windows and Linux exports are produced; the demo launcher opens
the 2D and 3D sandbox scenes and both boot headless.

This milestone is infrastructure and seams only. No gameplay is rewritten here. Prototype code that
a seam replaces is deleted in the same task (ADR-027).

## Task map

| ID | Task (GitHub issue title) | Tier | Size | Depends on |
|---|---|---|---|---|
| M0-01 | Pin the engine and align project configuration | config | S | — (done, PR #124) |
| M0-02 | Add the C# project and an interop probe | C# | M | M0-01 |
| M0-03 | Make CI build .NET, import headless, and export desktop | infra | M | M0-02 |
| M0-04 | Add GdUnit4 for GDScript and C# with smoke tests | infra | M | M0-03 |
| M0-05 | Add the benchmark harness skeleton | infra | M | M0-03 |
| M0-06 | Reconcile documentation with the real directory tree | docs | S | — (done by the 2026-12-14 docs consolidation) |
| M0-07 | Add the plugin type-registration scaffold | GDScript | S | M0-04 |
| M0-08 | Add the spatial adapter contract with 2D and 3D implementations | GDScript | M | M0-04 |
| M0-09 | Add the 2D demo skeleton | GDScript | M | M0-08 |
| M0-10 | Add the dimension-aware input and raycast seam | GDScript | M | M0-08, M0-11 |
| M0-11 | Reorganize the demo into feature scenes and a launcher | demo | M | M0-04, M0-09 |

Ordering: M0-02 → M0-03 → M0-04. After M0-04: M0-05, M0-07, and the dimension track
M0-08 → M0-09 → M0-11 → M0-10 run in parallel.

---

## M0-01 — Pin the engine and align project configuration

**Status:** done (PR #124: `project.godot` declares `4.8`; ADR-015 records the pin and checksums).
Runtime acceptance items that need the editor are re-verified by M0-03's headless import.

**Goal:** the project declares one explicit Godot .NET version, and all configuration files agree on it.

**In scope**
- Confirm the exact Godot `4.8` stable **.NET** editor build, its export templates, and
  `Godot.NET.Sdk/4.8.0` are published. Record the exact download names and checksums.
- Update `project.godot` `config/features` from `4.4` to the pinned version. Keep `Forward Plus`.
- Verify the 3D physics engine (`Jolt`) and the default 2D physics engine are supported by the pin.
- Review `export_presets.cfg` for Windows and Linux; keep the `dotnet/*` options; remove empty custom
  template paths only if they produce warnings.
- Record the pin in ADR-015. If the .NET build is not available, stop and amend ADR-015 to the latest
  available `4.x` .NET release before changing any toolchain file.

**Out of scope**
- Installing the editor on developer machines.
- CI changes (M0-03), macOS or console presets (M7-04), C# project creation (M0-02).
- Any script, scene, or input-map change.

**Part / tier:** build and configuration; no language tier.

**Feature slice:** the pinned .NET editor opens the project and runs the existing 3D demo.

**Contracts / events:** none.

**Touchpoints:** `project.godot`, `export_presets.cfg`, `docs/planning/plan/08-architecture-decisions.md`
(ADR-015 only), `docs/planning/plan/10-performance-budgets.md` (engine-build field only).

**Acceptance / tests**
- [ ] The pinned editor opens the project with no upgrade or missing-feature errors.
- [ ] `godot --headless --editor --quit` exits with code 0 on the pinned build.
- [ ] Windows and Linux presets validate once the matching export templates are installed.
- [ ] The existing 3D demo boots and can select and move a unit. Known pre-existing runtime warnings
      are recorded in the PR, not fixed here.
- [ ] ADR-015 states the exact editor build and SDK version.

**Depends on:** none.

**Size:** S.

**Agent notes:** edit `project.godot` through the editor where possible; the file is order-sensitive.
Do not commit `.godot/`. Do not silently downgrade: if the pin is unavailable, amend the ADR and say
so in the PR. The current project is `4.4` with a `dotnet` section but no C# project, so the editor
may offer to create one; decline here.

---

## M0-02 — Add the C# project and an interop probe

**Goal:** a minimal C# assembly builds with the pinned .NET SDK and is callable from GDScript.

**In scope**
- Add one root C# project using the exact `Godot.NET.Sdk` version selected in M0-01 and recorded in
  ADR-015, with the target framework required by that SDK
  (verify against the SDK documentation; do not guess).
- Align the project file name and `project/assembly_name`; prefer `Cohors` without a space.
- Add one `[GlobalClass]` C# node (for example `FrameworkInteropProbe`) with one pure method that
  returns a deterministic value.
- Add one GDScript test scene or script that instantiates the probe and asserts the value.
- Add C# build artifacts to `.gitignore`: `bin/`, `obj/`, `*.csproj.user`, and the Godot C# temp
  folders not already covered.
- Document the local build command in the root README.

**Out of scope**
- Moving gameplay scripts to C# (starts in M1 and M3).
- C# module assemblies, source generators, or NuGet dependencies.
- CI (M0-03).

**Part / tier:** build; C# medium tier.

**Feature slice:** a GDScript caller invokes a C# node and receives a value, proving the interop path.

**Contracts / events:** C# interop boundary only; no catalog ID.

**Touchpoints:** `Cohors.csproj`, `addons/cohors/dotnet/` (probe and assembly sources),
`tests/` (interop test), `.gitignore`, root `README.md`, `project.godot` (assembly name only).

**Acceptance / tests**
- [ ] `dotnet build` succeeds from a clean checkout with the pinned SDK.
- [ ] The editor imports the project and shows the C# node without script errors.
- [ ] Headless GDScript test calls the probe and asserts its return value.
- [ ] No generated `bin/`, `obj/`, or editor cache is staged.

**Depends on:** M0-01.

**Size:** M (four to five files).

**Agent notes:** Godot expects the C# project at the project root; source files may live under
`addons/cohors/dotnet/`. Keep the probe free of scene-tree dependencies so it can also run
under a plain `dotnet test` later. If the SDK requires a newer .NET runtime than the development
host, record the required runtime in the PR and M0-03.

---

## M0-03 — Make CI build .NET, import headless, and export desktop

**Goal:** CI proves that a clean checkout builds the C# assembly, imports the project, and exports
Windows and Linux desktop builds.

**In scope**
- Replace the `barichello/godot-ci:4.3` job with a pinned .NET-capable toolchain.
- Install the pinned Godot .NET editor, matching export templates, and the **.NET 10 SDK** (M0-02:
  GodotSharp 4.8.0 ships only `net10.0`, so `Cohors.csproj` targets `net10.0`), with caching.
- Run `dotnet build` before import.
- Run a headless import (`--headless --editor --quit` or the pin's equivalent) and fail on errors.
- Export the Windows and Linux presets; upload artifacts.
- Keep the workflow running on pull requests and `main`.
- Document the CI layout and local reproduction commands in `docs/ci.md` or the root README.

**Out of scope**
- Tests (M0-04), benchmarks (M0-05), macOS, consoles, code signing, release tagging.
- Running the demo scenes; headless import is enough for M0.

**Part / tier:** build and infrastructure; no gameplay tier.

**Feature slice:** a red/green CI status that reflects real .NET builds and desktop exports.

**Contracts / events:** none.

**Touchpoints:** `.github/workflows/`, `docs/ci.md` or `README.md`, `export_presets.cfg` (only if the
preset needs a dotnet option), `.gitignore`.

**Acceptance / tests**
- [ ] CI fails when `dotnet build` fails.
- [ ] CI fails when the project cannot import headless.
- [ ] CI produces Windows and Linux artifacts on a passing run.
- [ ] A cold run and a cached run both succeed.
- [ ] Workflow pins every downloaded tool by version and checksum where the publisher provides one.

**Depends on:** M0-02.

**Size:** M.

**Agent notes:** the `barichello/godot-ci` image family does not provide the .NET build at the pinned
version; verify before choosing an image. If no image exists, download the editor and templates in a
setup script. The editor download names differ per platform; keep the setup script explicit instead
of guessing URLs. Cache keyed by engine version, template version, and SDK version.

---

## M0-12 — Split the monorepo: Godot project into `godot/`, addon renamed to `addons/cohors/`

**Status:** done (#133). Added after M0-03; runs before M0-04.

**Goal:** the Godot project only sees Godot content, and the shippable framework is exactly one folder,
`godot/addons/cohors/`. Website, docs, native sources, and tooling stay outside the Godot project, so
nobody gets them in their game and the editor never imports them.

**In scope**
- Move `project.godot`, `export_presets.cfg`, `Cohors.csproj`, `Cohors.sln`, `icon.svg`,
  `addons/`, and `demo/` into `godot/`. Move export outputs to `godot/build/`.
- Rename `addons/rts_framework/` to `addons/cohors/` and update every `res://` path, `plugin.cfg`,
  autoloads, and `editor_plugins`. `.uid` sidecars move with their files; `uid://` references stay valid.
- Move CI scripts to `tools/ci/` and update `godot-ci.yml` to work in `godot/`.
- Add `.gitattributes` `export-ignore` for `website/`, `docs/`, `native/`, `tools/`, `.github/`, and
  agent folders, so the GitHub source archive has only the Godot project.
- Amend ADR-024 (repository layout and distribution: the release package is `addons/cohors/` only),
  and update `docs/STRUCTURE.md`, `docs/ci.md`, root `README.md`, `AGENTS.md`, `CLAUDE.md`, skills, the
  execution plans, and `website/content/docs/` that name the old paths.
- Keep the C# assembly name `Cohors`.

**Out of scope**
- Release packaging (zip, tagged package, `addon` branch): M7.
- Behaviour changes, demo reorganization (M0-11), new modules.

**Part / tier:** repository layout and build; no gameplay tier.

**Feature slice:** opening `godot/project.godot` runs the existing 3D demo. CI builds, imports, and exports
from `godot/`.

**Contracts / events:** none (paths only).

**Touchpoints:** repository root, `godot/`, `.github/workflows/`, `tools/ci/`, `.gitattributes`,
docs listed above.

**Acceptance / tests**
- [ ] No `project.godot` at the repository root; the Godot project is `godot/`.
- [ ] Headless import of `godot/` reports no missing dependency or script error, and imports nothing
      from `website/`.
- [ ] `dotnet build godot/Cohors.csproj`, the interop check, and both exports pass in CI.
- [ ] `git grep rts_framework` returns only historical ADR text and changelog context.
- [ ] `git archive HEAD` contains no `website/`, `docs/`, or `.github/`.

**Depends on:** M0-03.

**Size:** M (mostly renames).

**Agent notes:** use `git mv` so history follows. Revert `.import` rewrites caused only by reimport.
Nothing is public before 0.1.0 (ADR-027): no compatibility shims for old paths.

---

## M0-04 — Add GdUnit4 for GDScript and C# with smoke tests

**Goal:** one test command runs GDScript tests and C# tests locally and in CI.

**In scope**
- Add the test framework addon at a pinned version that supports the pinned Godot .NET release.
- Add one GDScript smoke test that loads an existing script or scene.
- Add one C# smoke test covering pure logic (the interop probe or an `EntityId` placeholder).
- Add a CI job that runs both suites headless and publishes the result.
- Document the local command and the minimum test layout.

**Out of scope**
- Rewriting code to be testable; tests target what already exists or the M0 probe.
- Coverage gates, mutation testing, or performance tests.

**Part / tier:** test infrastructure; GDScript and C#.

**Feature slice:** a failing assertion in either language turns CI red.

**Contracts / events:** test runner only; no catalog ID.

**Touchpoints:** `addons/gdUnit4/` or the chosen runner, `tests/gdscript/`, `tests/csharp/`,
`.github/workflows/`, `README.md`.

**Acceptance / tests**
- [ ] The GDScript smoke test passes locally headless.
- [ ] The C# smoke test passes locally.
- [ ] CI runs both suites and fails on an assertion failure.
- [ ] The versions of the runner, engine, and SDK are recorded.

**Depends on:** M0-03.

**Size:** M.

**Agent notes:** verify the runner's Godot 4.8 and C# support before committing to it. GdUnit4 is
distributed as an addon; NuGet IDs for its C# package are not guaranteed. If C# support is missing,
use the runner for GDScript and a separate `dotnet test` project for pure C# logic, and record the
split. Do not add a test dependency that cannot run on Windows, Linux, and macOS.

---

## M0-05 — Add the benchmark harness skeleton

**Goal:** a headless runner can execute a scenario and write a machine-readable report with separate
frame and simulation timings.

**In scope**
- Add `benchmarks/` with a runner entry point callable from the command line.
- Define the report schema (versioned JSON): engine build, git commit, scenario ID, dimension, unit
  count, seed, warm-up, measured runs, frame p50/p95/p99, tick p50/p95/p99, per-system timings,
  memory, and notes.
- Add one trivial smoke scenario (for example fixed-step empty ticks) to prove the pipeline.
- Add a Markdown renderer for the same data.
- Document how to run it headless and where reports are written.
- Declare the `IBenchmarkScenario` shape as C-20 in the planning docs; the full contract can be
  implemented in GDScript first and mirrored later.

**Out of scope**
- The reference workloads and unit counts (M0.5-01).
- Baseline measurement (M0.5-02), thresholds (M0.5-03), CI gating (M0.5-04).
- Profiler integrations beyond `Performance` and explicit timers.

**Part / tier:** performance infrastructure; GDScript now, C# and C++ adapters later.

**Feature slice:** `godot --headless` runs a scenario and emits `report.json` plus `report.md`.

**Contracts / events:** C-20 (`IBenchmarkScenario`, `BenchmarkReport`).

**Touchpoints:** `benchmarks/`, `tests/` (schema test), `.github/workflows/` only if a smoke run is
added, `docs/planning/plan/10-performance-budgets.md` (schema reference only).

**Acceptance / tests**
- [ ] A clean checkout can run the smoke scenario headless.
- [ ] The JSON validates against the documented schema.
- [ ] Frame and tick timings are separate fields and never summed.
- [ ] A failing scenario exits non-zero.
- [ ] The Markdown report renders without external tooling.

**Depends on:** M0-03.

**Size:** M.

**Agent notes:** use monotonic time and discard warm-up samples. Record the Godot build string and
the git commit, because a report without them is not reproducible. Do not make the runner depend on
the editor UI. Keep the schema additive so M0.5 can add fields without breaking consumers.

---

## M0-06 — Reconcile documentation with the real directory tree

**Status:** done by the 2026-12-14 documentation consolidation (branch
`docs/consolidate-development-path`), which supersedes PRs #127, #128, and #129 and follow-up #126.

**Goal:** documentation describes the repository that exists and the plan that will be executed, with
no contradictory or stale pages.

**Outcome**
- `docs/STRUCTURE.md`, root `README.md`, `docs/README.md`, and the website docs describe the real
  tree and the target layout.
- Legacy prototype documentation (website `components/`, `managers/`, `states/`, `core/`,
  `entities/`, `features/` pages, and `docs/features/`, `docs/tutorials/`) is deleted, not bannered
  (ADR-027). One website page, *Prototype status*, maps each prototype piece to the task replacing it.
- Known prototype runtime defects are listed in that page with the replacing task.
- `docs/planning/execution/SEQUENCE.md` records the task order, status, and blocked items.

**Depends on:** none.

---

## M0-07 — Add the plugin type-registration scaffold

**Goal:** the editor plugin has one data-driven registration list that later tasks extend, and it
registers and unregisters cleanly.

**In scope**
- Replace the commented block in `plugin.gd` with a registration table (name, base class, script,
  icon) and `add_custom_type`/`remove_custom_type` loops that mirror each other.
- Register no prototype types: entities, managers, and components are replaced in M1–M6, and each
  replacing task adds its public types to the table (C-21).
- Update `plugin.cfg` description and version to `0.0.x` (pre-release).
- Add a test that every script in the table parses and that disabling and re-enabling the plugin
  produces no duplicate-type errors.

**Out of scope**
- Icons, inspector plugins, validation warnings, module UI (M7-01).

**Part / tier:** editor; GDScript light tier.

**Feature slice:** the plugin enables and disables without errors, and adding a row to the table
makes a type appear in the Add Node dialog.

**Contracts / events:** C-21 (plugin registration portion only).

**Touchpoints:** `addons/cohors/plugin.gd`, `addons/cohors/plugin.cfg`,
`tests/gdscript/`.

**Acceptance / tests**
- [ ] `godot --headless --editor --quit` exits 0 with the plugin enabled.
- [ ] Disabling and re-enabling the plugin produces no duplicate-type errors.
- [ ] The table is the only place that names registered types.
- [ ] No commented-out registration code remains.

**Depends on:** M0-04.

**Size:** S.

**Agent notes:** registering prototype classes now would only create types to delete later. Keep the
table empty or limited to types introduced by merged M0 tasks (for example the spatial adapters).

---

## M0-08 — Add the spatial adapter contract with 2D and 3D implementations

**Goal:** components and managers can read and write an entity's simulation transform without
assuming `Node2D` or `Node3D`.

**In scope**
- Define `ISpatialAdapter` (C-03) as a small documented method set: get and set simulation position,
  get forward direction, get dimension, and apply a transform back to the host node.
- Add a `Node2D` adapter and a `Node3D` adapter.
- Keep the contract free of gameplay logic and of the scene tree beyond the host node.
- Add unit tests for round-trip position, forward direction, and dimension reporting on both adapters.
- Document which systems must use the adapter instead of reading `position` or `global_position`.

**Out of scope**
- Replacing `Raycaster` or input (M0-10), selection (M1-08), movement (M3-02).
- MultiMesh or presentation adapters (M4-04).
- Height/elevation semantics beyond forwarding the host transform.

**Part / tier:** core; GDScript light tier.

**Feature slice:** one unit-like node can move through the adapter in a 2D scene and a 3D scene with
identical calling code.

**Contracts / events:** C-03 (`ISpatialAdapter`).

**Touchpoints:** `addons/cohors/core/spatial/`, `tests/gdscript/`, `docs/`.

**Acceptance / tests**
- [ ] Both adapters pass the same contract test.
- [ ] Setting a position updates the host node and reading it round-trips within tolerance.
- [ ] Forward is normalized and zero-safe.
- [ ] The dimension value is explicit, not inferred from a node cast at each call.
- [ ] No existing script is forced to adopt the adapter yet.

**Depends on:** M0-04.

**Size:** M.

**Agent notes:** the simulation is dimension-agnostic (2D plane plus optional height); do not bake
`Vector3` into the contract. Avoid a class hierarchy that C# cannot consume: the contract is a
method set verified by a conformance test, and implementations may be GDScript or C#. `Node2D` and
`Node3D` have no common transform base, which is the reason for this task.

---

## M0-09 — Add the 2D demo skeleton

**Goal:** a minimal 2D sandbox scene boots headless and uses the same core scripts as the 3D scene.

**In scope**
- Add `demo/sandbox/sandbox_2d.tscn` with a `Node2D` world, a `Camera2D`, one simple unit node, and a
  visible ground or grid.
- Use the spatial adapter from M0-08 for the unit's position.
- Reuse the same input actions (`select`, `command`, camera actions) but do not implement selection
  or commands yet.
- Add a boot check that loads the scene headless and quits after a few frames.
- Add `demo/sandbox/README.md`: what the scene shows and how to run it.

**Out of scope**
- Selection, commands, vision, navigation, and UI (M1 and later).
- Moving the existing 3D scene or adding the launcher (M0-11).
- MultiMesh or large unit counts (M4).

**Part / tier:** demo; GDScript light tier.

**Feature slice:** the 2D sandbox boots and shows one unit with a working 2D camera.

**Contracts / events:** C-03.

**Touchpoints:** `demo/sandbox/`, `tests/gdscript/`.

**Acceptance / tests**
- [ ] The 2D scene loads headless without errors.
- [ ] The unit is visible and its position is set through the adapter.
- [ ] The camera pans and zooms with the shared input actions.
- [ ] The existing 3D scene still boots.
- [ ] No script assumes `Camera3D` or `Node3D`.

**Depends on:** M0-08.

**Size:** M.

**Agent notes:** demos are technical feature scenes, not a game (see SEQUENCE.md §Demos). Keep the
scene minimal; this is a boot proof. Set the 2D camera limits so edge scrolling is testable without a
large map.

---

## M0-10 — Add the dimension-aware input and raycast seam

**Goal:** input code can pick a world position and project a world position to screen in either 2D or
3D without calling 3D-only globals.

**In scope**
- Introduce an input/spatial service behind C-03 that provides screen-to-world picking and
  world-to-screen projection for the active dimension.
- Provide a 2D implementation (`Camera2D` + physics point query or a defined picking rule) and a 3D
  implementation that picks the ground and units.
- Delete the `Raycaster` autoload and `core/raycaster.gd`; switch the call sites in
  `SelectionManager` and `CommandManager` to the seam (call-site change only, no behaviour rewrite).
- Move collision-mask choices into an exported or profile value instead of hardcoded `3`, `5`, `255`.
- Add tests for projection round-trip with a fixed camera, and an integration check that 3D picking
  still hits the ground and units.

**Out of scope**
- Rewriting selection or commands beyond the call-site switch (M1-08, M1-09).
- Input remapping UI.

**Part / tier:** core and input; GDScript light tier.

**Feature slice:** the same caller obtains a world point and a screen point in the 2D demo and the
3D demo.

**Contracts / events:** C-03.

**Touchpoints:** `addons/cohors/core/raycaster.gd`, `addons/cohors/core/input/` or
`core/spatial/`, `addons/cohors/features/selection/selection_manager.gd` (call sites only),
`addons/cohors/features/command/command_manager.gd` (call sites only), `project.godot`
(remove the autoload), `tests/gdscript/`.

**Acceptance / tests**
- [ ] The 3D demo selects units and issues move commands through the seam.
- [ ] The 2D demo can convert a screen point to a world point.
- [ ] No new hardcoded collision masks remain in the input seam.
- [ ] No `Raycaster` autoload or reference remains.
- [ ] Tests do not depend on the editor being open.

**Depends on:** M0-08, M0-11.

**Size:** M.

**Agent notes:** this is a seam, not a rewrite of selection or commands. Screen projection differs between 2D and 3D;
test with a fixed camera transform rather than the live viewport.

---

## M0-11 — Reorganize the demo into feature scenes and a launcher

**Goal:** `demo/` becomes a set of small technical scenes, one folder per feature, each with a 2D and
a 3D scene, opened from one launcher. Later tasks add their feature folder to this layout.

**In scope**
- Move `demo/game.tscn` to `demo/sandbox/sandbox_3d.tscn`.
- Move shared demo content (`scenes/`, `scripts/`, `materials/`, `assets/`) to `demo/common/`.
- Add `demo/launcher.tscn` as `run/main_scene`: a list of feature scenes built from a small Resource
  table (name, description, 2D scene, 3D scene) so later tasks add one row.
- Add a headless boot check that opens every scene in the table.
- Update every doc that names the old paths.

**Out of scope**
- Changing the behaviour of the moved scenes.
- Gameplay, menus beyond the scene list, or art.

**Part / tier:** demo; GDScript light tier.

**Feature slice:** running the project opens the launcher; picking *Sandbox* opens the 2D or 3D
sandbox.

**Contracts / events:** none.

**Touchpoints:** `demo/`, `project.godot`, `tests/gdscript/`, `README.md`, `docs/STRUCTURE.md`,
`website/content/docs/`.

**Acceptance / tests**
- [ ] `demo/` contains only `launcher.tscn`, `common/`, and feature folders.
- [ ] No scene or resource has a broken `res://` or `uid://` reference.
- [ ] The boot check opens every launcher entry headless.

**Depends on:** M0-04, M0-09.

**Size:** M (mostly renames; renames do not count toward the size limit).

**Agent notes:** `.uid` sidecars move with their files; verify with a headless import that no
dependency is reported missing. Benchmarks are not demos: workload scenes stay in `benchmarks/`.

---

## M0 completion checklist

- [x] The pinned .NET editor opens the project. (#124, #131)
- [x] `dotnet build` is green in CI. (#132)
- [x] Headless import is green in CI. (#132)
- [x] The test runner executes both languages. (#135)
- [x] Windows and Linux exports are produced. (#132)
- [x] The benchmark smoke scenario writes JSON and Markdown. (#138)
- [x] The plugin registration table works and no commented registration code remains. (#136)
- [x] The launcher and the 2D and 3D sandbox scenes boot headless. (#140, #141)
- [x] ADR-015 names the exact engine and SDK versions. (#124, #131)
- [x] The `Raycaster` autoload is gone; prototype code replaced by a seam is deleted. (#142)

## Deferred to later milestones

- Real workloads, baselines, and budgets: M0.5.
- Entity identity, events, modules, typed components: M1.
- Navigation and movement: M2 and M3.
- Simulation and presentation: M4.
- Vision, gameplay, editor UI, release: M5, M6, M7.
