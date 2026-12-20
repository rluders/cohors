# Execution Plans — Index and Task Schema

Status: **published backlog; M0 in progress** (reconciled 2026-12-14). This folder is the canonical detailed backlog;
`../plan/11-execution-plan.md` is the short index and points here. It is planning material only; it
contains no code.

The plans describe the reimplementation work that replaces the current prototype addon with the architecture described in `plan/01` to `plan/10`, under ADR-001 to ADR-027. Task order, status, and blocked items are tracked in [SEQUENCE.md](SEQUENCE.md). Cohors is a monorepo: the reusable Godot framework is in `addons/cohors/`, the runnable consumer/demo project is in `demo/`, and the customer-facing documentation site is in `website/`. Tasks may touch one or more workspaces; every issue must name its relevant touchpoints.

Every task is written as a standalone GitHub issue. The shape is deliberate: an autonomous workflow
such as **Amaru Light** can claim one issue, run one coding-agent session (Claude Code, Codex,
OpenCode, IBM Bob, or similar), run the project checks, open a pull request, and keep fixing it from
review and CI until a human merges it. Amaru Light is an agentic workflow, not a coding agent.

## 1. The non-negotiable rules

1. **One task equals one issue equals one pull request.** Never bundle two behaviors into one PR.
2. **Small.** A task should touch roughly one to five files and stay around or below 300 changed
   lines, excluding generated files. If a task grows past that, it is split before work starts.
3. **One behavior.** A PR adds or changes exactly one observable behavior, plus its tests.
4. **Green after every merge.** Once the test runner exists (M0-04), the pinned editor imports the
   project, `dotnet build` succeeds, tests pass, and the 3D demo boots headless. Require the 2D demo
   to boot headless once M0-09 creates it. Before M0-04, the equivalent build and headless-import
   checks must pass. "Boots" means the demo as updated by the same PR, not the prototype behaviour.
5. **Tests travel with the change.** Bug fixes ship a regression test. Tier migrations ship an
   equivalence test and a before/after benchmark.
6. **Replace, do not shim (ADR-027).** Nothing is public before `0.1.0`. A replacement deletes the
   code, scenes, autoloads, and docs it replaces in the same PR; no deprecated aliases, legacy flags,
   or deprecation warnings. Deleted legacy files do not count toward the size limit.
7. **Batch at boundaries.** Never call across GDScript/C#/C++ once per entity per frame (ADR-009).
8. **Depend only on declared tasks.** If a task needs something not listed in `Depends on`, the split
   is wrong. `Depends on` lists task IDs only, never a whole milestone.
9. **Docs travel with the change.** A PR that adds or changes public behaviour updates the matching
   page in `website/content/docs/` and the affected demo in the same PR.

## 2. Issue template

Every task issue must preserve the canonical task definition and use this shape. The task heading is the GitHub issue title.

- **Goal:** the single outcome.
- **In scope:** concrete changes the PR makes.
- **Out of scope:** explicitly excluded, so the agent does not expand the PR.
- **Part / tier:** the workspace, module, and language tier (GDScript light, C# medium, C++ high).
- **Feature slice:** the end-to-end result that is demonstrable after the PR.
- **Contracts / events:** catalog IDs created or consumed.
- **Touchpoints:** exact files/directories and workspace the PR is expected to read or write.
- **Acceptance / tests:** checklist the PR must satisfy.
- **Depends on:** earlier task IDs that must be merged first.
- **Size:** `S` (1 to 3 files) or `M` (4 to 5 files, split if it exceeds ~300 lines).
- **Agent notes:** traps, known bugs, and constraints.

## 3. Refinement pre-work

When an issue becomes Ready in [SEQUENCE.md](SEQUENCE.md) and before implementation starts, add a
**Refinement** comment to it using [the refinement template](../templates/issue-refinement.md). Refinement is a pre-work stage:
research the current implementation, measure where needed, define contracts and invariants, draw
data-flow/state diagrams where useful, compare approaches, and turn remaining questions into explicit
maintainer decisions. Keep evidence and hypotheses separate.

The comment should be tailored to the issue, not a blank questionnaire. At minimum it identifies
the first research tasks, contracts or measurements to settle, likely approaches to compare, relevant
diagrams, and a proposed readiness gate. Do not block simple documentation or narrowly scoped work
with unnecessary ceremony; mark sections not applicable with a reason. Do not begin implementation
until material ambiguities are resolved. Refinement does not change task scope or the one-issue /
one-PR rule.

## 4. Definition of Done (PR body)

- Summary and linked issue.
- Part and tier.
- Contracts added and consumed.
- Events added and consumed.
- Tests, and a benchmark when the task is performance-relevant.
- Demo proof in 2D and 3D when the feature is dimension-agnostic.
- Legacy code, scenes, and docs removed by this PR (ADR-027), and published docs updated.

## 5. GitHub label taxonomy

The following taxonomy reflects the repository's current labels. GitHub milestones provide milestone grouping; there are no `milestone:*` labels.

### Type
- `type:feature` — planned feature work. Use existing GitHub issue-kind labels such as `bug`, `enhancement`, `documentation`, or `question` where appropriate.

### Tier
- `tier:gdscript` — GDScript implementation, editor integration, glue, and demo scripting.
- `tier:csharp` — C#/.NET implementation and managed gameplay logic.
- `tier:cpp` — C++20/GDExtension implementation and native kernels.

Use multiple tier labels only when a task deliberately crosses that boundary and includes integration/equivalence work. Do not use the former standalone labels `GDScript`, `C#`, or `C++`.

### Area
Current area labels: `area:ci`, `area:core`, `area:ecs`, `area:editor`, `area:gameplay`, `area:movement`, `area:navigation`, `area:simulation`, and `area:vision`.

Choose the narrowest accurate area. Add new area labels only for durable subsystems and with repository-owner approval.

### Supporting labels
Current supporting labels include `compatibility` (meaning: the task deletes prototype code it replaces; to be renamed `legacy-removal`), `documentation`, `performance`, `release`, `testing`, and `tooling`. Standard issue labels (`bug`, `duplicate`, `enhancement`, `good first issue`, `help wanted`, `invalid`, `question`, `suggestion`, `wontfix`) remain available. Apply priority/status labels only when explicitly triaged; do not infer them from milestone order.

Branch naming: `m<milestone>/<task-id>-<slug>`, for example `m0/M0-02-dotnet-project`.

## 6. Contract catalog

| ID | Contract | Owner milestone |
|---|---|---|
| C-01 | `EntityId`: index plus generation, packed as a 64-bit value ([docs/identity.md](../../identity.md)) | M1 |
| C-02 | `EntityRegistry`: spawn, despawn, lookup, iterate ([docs/identity.md](../../identity.md#registry-c-02)) | M1 |
| C-03 | `ISpatialAdapter`: get/set simulation position, forward, dimension; Node2D and Node3D adapters | M0 |
| C-04 | `EventChannel` and `GameEvent`: typed, editor-wired gameplay events ([docs/events.md](../../events.md)) | M1 |
| C-05 | `ModuleSpec` and `ModuleRegistry`: inputs, outputs, dependencies, backends, enable/disable ([docs/modules.md](../../modules.md)) | M1 |
| C-06 | `Command` (type, team, recipient IDs, target), `CommandQueue`, and `ICommandValidator` ([docs/commands.md](../../commands.md)) | M1 |
| C-07 | `INavigationBackend` and `NavigationProfile` ([docs/navigation.md](../../navigation.md)) | M2 |
| C-08 | `NavigationWorld`: chunked grid with cost, elevation, obstacle, and revision ([docs/navigation.md](../../navigation.md#grid-world-c-08)) | M2 |
| C-09 | `IMovementBackend` and steering stages (seek, arrive, separation, avoidance) | M3 |
| C-10 | `ISpatialIndex`: neighbor queries (spatial hash) with batch access | M3 |
| C-11 | `IFormation` and `FormationLayout` (slots and assignment) | M3 |
| C-12 | `SimulationWorld`: create units, submit commands, step | M4 |
| C-13 | `SnapshotBuffer`: double-buffered packed arrays plus dirty-ID list | M4 |
| C-14 | `IPresentationAdapter`: bind `EntityId` to a visual and update from a snapshot | M4 |
| C-15 | `IVisionBackend`: grid visibility, reveal, fog, batch access | M5 |
| C-16 | `ICombat` and damage model (damageable, attack, targeting) | M6 |
| C-17 | `IEconomy` (resource amounts, gather, collect) | M6 |
| C-18 | `IProduction` (queues and progress) | M6 |
| C-19 | `IAbility` and `ISquad` | M6 |
| C-20 | `IBenchmarkScenario` and `BenchmarkReport` (JSON) | M0 (workloads in M0.5); declared in M0-05, see `docs/benchmarks.md` |
| C-21 | `IEditorModule` and plugin registration | M7 |
| C-22 | `IComponent` and typed capability access ([docs/components.md](../../components.md)) | M1 |
| C-23 | `TaskScheduler`, `ITaskHandler`, `ITaskProvider` and task lifecycle events ([docs/tasks.md](../../tasks.md)) | M8 |

## 7. Event catalog

| ID | Event | Notes |
|---|---|---|
| E-01 | `EntitySpawned`, `EntityDespawned` | domain |
| E-02 | `EntitySelected`, `EntityDeselected`, `SelectionChanged` | domain |
| E-03 | `OrderIssued`, `OrderCompleted`, `OrderFailed` | domain |
| E-04 | `DamageApplied`, `EntityDestroyed` | domain |
| E-05 | `ResourceCollected`, `ResourceDepleted` | domain |
| E-06 | `ProductionQueued`, `ProductionStarted`, `ProductionProgress`, `ProductionCompleted` | domain |
| E-07 | `VisionChanged`, `EntityRevealed`, `EntityHidden` | batched |
| E-08 | `StateChanged` | node-local signal only |
| E-09 | `SimulationTicked`, `SnapshotReady` | batched, never per entity per frame |
| E-10 | `ModuleRegistered`, `ModuleWarning` | framework |
| E-11 | `OwnershipChanged` | domain; one per accepted ownership transfer, after the write ([ownership.md](../../ownership.md)) |

## 8. Milestone index

| Milestone | Plan | Tasks | Goal | Exit criteria |
|---|---|---|---|---|
| M0 | [M0-foundation.md](M0-foundation.md) | 11 | Foundation and guardrails | Pinned .NET editor opens; CI builds .NET, imports, tests, exports; 2D and 3D demos boot |
| M0.5 | [M0.5-baseline.md](M0.5-baseline.md) | 4 | Baseline and budgets | Reproducible baseline and approved metric values recorded |
| M1 | [M1-contracts.md](M1-contracts.md) | 10 | Identity, events, modules | Entities have IDs; typed components; modules register; selection and commands use IDs |
| M2 | [M2-navigation.md](M2-navigation.md) | 11 | Navigation | Grid and navmesh backends, A*, Dijkstra, flow fields, native kernels, overlays |
| M3 | [M3-movement.md](M3-movement.md) | 9 | Movement, steering, crowd, formations | One movement source; native spatial index and steering; 1k crowd in budget |
| M4 | [M4-simulation.md](M4-simulation.md) | 9 | Simulation world and presentation | Fixed tick, snapshots, 2D/3D plus MultiMesh; 5k demo |
| M5 | [M5-vision.md](M5-vision.md) | 5 | Vision and minimap | Grid visibility backend; no per-unit vision nodes; 2D/3D parity |
| M6 | [M6-gameplay.md](M6-gameplay.md) | 8 | Gameplay modules | Combat, economy, production, squads, abilities; two feature demos |
| M7 | [M7-editor-release.md](M7-editor-release.md) | 5 | Editor, docs, release | Documented API, debug dock, `0.1.0` release, 5k/10k report |

Total: **72 tasks**, each one pull request. The per-milestone file is the single source of truth for
its task IDs, scope, dependencies, and acceptance criteria. Changes on 2026-12-14: M0-11 added (reorganize `demo/`
into feature scenes with a launcher), M1-07 retired (prototype combat fixes; superseded by M6-01/M6-02), M6-07
split into M6-07 (economy/production feature demo) and M6-08 (combat/squads feature demo).
Demos are technical feature scenes, not games (SEQUENCE.md §Demos).

## 9. Global sequencing

The ordered task path, the dependency graph, current status, and blocked items are in
[SEQUENCE.md](SEQUENCE.md). Rules that shape it:

- Milestones close in order: M0 → M0.5 → M1 → M2 → M3 → M4 → M5 → M6 → M7. Work from a later
  milestone may start early only when every declared dependency is merged.
- Each required C++ kernel (ADR-026) is ported inside the milestone that introduces it: the native
  scaffold (M2-08) needs only the CI and test runner, so M2, M3, and M5 each close with their ports.
- Never start a native port before its C# interim exists. Equivalence tests may be added in the same
  PR as the port, but they must pass before that PR merges.
- The only measurement-driven tier decision left is the `SimulationWorld` tick and storage (M4-08).
- Docs, demos, and editor work run alongside the core track once their prerequisites exist.

## 10. Repository and CI context

Cohors is a monorepo; only `godot/` is a Godot project (ADR-024, M0-12). `godot/addons/cohors/` contains the reusable Godot addon (the only shipped folder), `godot/demo/` contains the demo scenes, `website/` contains the Next.js/Fumadocs documentation site, and `docs/` contains internal engineering material. `project.godot` declares Godot 4.8 (M0-01, done). The Godot workflow (M0-03, done) builds .NET, imports headless, and exports Windows and Linux on the pinned toolchain; see `docs/ci.md`. Godot paths in plans are relative to `godot/`.

## 11. GitHub publication status

Milestones and task issues are published. GitHub must be kept in sync with this folder: issue
bodies match the task text, `Depends on` is mirrored as native blocked-by links, and issue state
matches the Status column in [SEQUENCE.md](SEQUENCE.md). The pending sync actions are listed in
SEQUENCE.md §GitHub sync.

The generic "Refinement pre-work" and "Full refinement" comments posted on 2026-12-12 are
boilerplate: several cite the wrong research focus (for example M0-06 describes CI toolchain work)
and all of them recommend compatibility shims, which ADR-027 rejects. Treat them as superseded.
Refine an issue with [the template](../templates/issue-refinement.md) when it becomes the next
Ready task, not in bulk.
