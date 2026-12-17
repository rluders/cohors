# 07 — Repository Audit Checklist

Refreshed: **2026-12-14** (after PR #124 and the documentation consolidation). The original
2026-12-12 snapshot is kept in [`../reports/2026-12-12-monorepo-audit.md`](../reports/2026-12-12-monorepo-audit.md).

A checked item records inspected evidence. Unchecked items name the task that produces the evidence;
items without a task are listed in [SEQUENCE.md §5](../execution/SEQUENCE.md).

Legend: [x] verified · [~] partly verified · [ ] open (owner task in parentheses)

## 1. Toolchain and CI

- [x] `project.godot` declares Godot 4.8 with Forward Plus (PR #124, M0-01).
- [x] ADR-015 records the Godot 4.8-stable .NET artifacts and SHA-256 checksums, `Godot.NET.Sdk 4.8.0`, and .NET 10.
- [x] `project.godot` has a `[dotnet]` section but no `.csproj` exists yet (M0-02).
- [x] The Godot workflow still uses `barichello/godot-ci:4.3` and only exports Windows/Linux; it does not validate the pin (M0-03).
- [x] Website workflow runs Node 22.15.0, `npm ci`, typecheck, build, and Pages deployment.
- [ ] .NET build, headless import, desktop exports on the pinned toolchain (M0-03).
- [ ] Test runner for GDScript and C# (M0-04); demo boot checks (M0-09, M0-11).
- [ ] Native build, Catch2, and extension load check (M2-08).
- [ ] Path-aware CI: website-only changes skip Godot jobs; shared files run both (M0-03).

## 2. Framework prototype (to be replaced)

- [x] Layout is `addons/cohors/{core,entities,features}`; features: camera, combat, command, construction, resource, selection, state_machine, vision.
- [x] Plugin registration is commented out; the plugin is a no-op (M0-07).
- [x] `Raycaster` and `Signals` autoloads; `Signals` is empty (M0-10, M1-11). `Raycaster` was removed in M0-10 (picking seam).
- [x] Movement: one `NavigationAgent3D` per unit driven from `_physics_process`, plus the demo `MoveState` writing movement (M3-02, M3-08).
- [x] Commands: per-frame raycast and `call_group("team_N_selected", ...)` dispatch (M1-09).
- [x] Selection: `units` group scan with screen projection (M1-08, M4-06).
- [x] Vision: per-revealing-unit `DynamicCircle2D` and `VisibilityShape3D` nodes (M5-03).
- [x] Combat prototype defects: invalid `in_range` math, `damageable_comonent` typo, double destroy emission (M6-01, M6-02; M1-07 retired).
- [x] Public-API inventory is not needed before `0.1.0`: nothing is public yet (ADR-027).
- [ ] Measured cost of each path; source-level candidates are hypotheses until M0.5-02.

## 3. Navigation, movement, simulation, vision

- [x] No grid, A*/Dijkstra, flow field, spatial index, simulation world, or grid vision exists yet.
- [ ] Navmesh backends without agents (M2-02); grid bake and obstacle revisions (M2-04, M2-05).
- [ ] Target reach, no tunnelling, exactly-once completion, stuck recovery (M3-02).
- [ ] One ID space for Node and simulation entities (M4-02).
- [ ] 2D/3D parity for navigation, movement, and vision (M2-11, M3-02, M5-05).

## 4. C# and native readiness

- [x] ADR-001/026 define the tiers and the required C++ kernel list.
- [ ] Multi-assembly C# build and export (M0-02, M0-03).
- [ ] GdUnit4 on Godot 4.8 with C# (M0-04).
- [ ] godot-cpp matching 4.8; Godot-free core boundary; batch marshalling (M2-08).
- [ ] Equivalence tests and before/after benchmarks for every port (M2-09, M2-10, M3-04, M3-05, M5-02).
- [ ] Desktop native builds for Windows, Linux, macOS (M7-04); console feasibility (M7-05).

## 5. Documentation and demos

- [x] One documentation map ([`../../README.md`](../../README.md)); planning precedence defined in [`../README.md`](../README.md).
- [x] Legacy prototype API pages and internal tutorials deleted; the website *Prototype status* page maps each prototype piece to its replacing task.
- [x] Demos defined as technical feature scenes (SEQUENCE.md §Demos).
- [ ] Demo launcher and feature folders (M0-11 onward).
- [ ] Link check for website and internal docs in CI (M0-03 or a follow-up).
- [ ] Clean-project install guide verified end to end (M7-03).

## 6. Release and platforms

- [x] ADR-022: desktop and consoles; no browser or mobile.
- [x] ADR-023/027: no compatibility promise before `0.1.0`; SemVer `0.x` after.
- [x] Framework, demos, and website version together; the website documents the latest `main` until `0.1.0`, then the latest release.
- [ ] Release pipeline and Asset Library package (M7-04).
- [x] Console decision with evidence (M7-05): deferred, nothing validated; see performance/scale.

## 7. GitHub governance

- [x] Nine milestones and the task issues exist.
- [~] Issue bodies, labels, dependency links, and states differ from the canonical tasks; the exact sync list is in [SEQUENCE.md §8](../execution/SEQUENCE.md).
- [ ] Issue and PR templates enforcing the Definition of Done (execution README §4) — follow-up to M0-03.
