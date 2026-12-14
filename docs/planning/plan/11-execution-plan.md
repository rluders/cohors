# 11 — Execution Plan (Index)

Status: **M0 in progress** (reconciled 2026-12-14). This is the short index. The detailed, per-milestone backlog is in
[`../execution/`](../execution/README.md); that folder is the single source of truth for task IDs,
scope, dependencies, and acceptance criteria.

This plan operationalizes `06-roadmap-and-milestones.md` under the decisions in
`08-architecture-decisions.md` (ADR-001 to ADR-027), the tier rules in
`09-language-tiers-and-extensibility.md`, and the budgets in `10-performance-budgets.md`.

It is architecture and execution guidance; it does not itself implement the addon. Cohors is a monorepo containing the Godot project in `godot/` (ADR-024) with the reusable framework addon in `godot/addons/cohors/` and the demo scenes in `godot/demo/`, the Next.js/Fumadocs website in `website/`, and internal engineering material in `docs/`.

## The rule that governs every task

**One task equals one GitHub issue equals one pull request.** A task has one observable behavior, adds
or updates its tests, and stays small enough for one agent session: roughly one to five files and at
most about 300 changed lines excluding generated files. If a task grows past that, it is split before
work starts.

Each issue is shaped so an autonomous workflow such as **Amaru Light** can claim it, run one
coding-agent session (Claude Code, Codex, OpenCode, IBM Bob, or similar), run the project checks, open
a pull request, and keep fixing it from review and CI until a human merges it. Amaru Light is an
agentic workflow, not a coding agent.

The full issue template, labels, contract catalog, event catalog, and Definition of Done are in
[`../execution/README.md`](../execution/README.md).

## Milestones

| Milestone | Detailed plan | Tasks | Goal |
|---|---|---|---|
| M0 | [M0-foundation.md](../execution/M0-foundation.md) | 11 | Foundation and guardrails |
| M0.5 | [M0.5-baseline.md](../execution/M0.5-baseline.md) | 4 | Baseline and budgets |
| M1 | [M1-contracts.md](../execution/M1-contracts.md) | 10 | Identity, events, modules |
| M2 | [M2-navigation.md](../execution/M2-navigation.md) | 11 | Navigation |
| M3 | [M3-movement.md](../execution/M3-movement.md) | 9 | Movement, steering, crowd, formations |
| M4 | [M4-simulation.md](../execution/M4-simulation.md) | 9 | Simulation world and presentation |
| M5 | [M5-vision.md](../execution/M5-vision.md) | 5 | Vision and minimap |
| M6 | [M6-gameplay.md](../execution/M6-gameplay.md) | 8 | Gameplay modules |
| M7 | [M7-editor-release.md](../execution/M7-editor-release.md) | 5 | Editor, docs, release |

Total: **72 tasks**. Exit criteria are in each milestone file and in the execution README.

## Where to look

- What to work on next, what is blocked, and why: [`../execution/SEQUENCE.md`](../execution/SEQUENCE.md).
- Task schema, rules, labels, contract and event catalogs: [`../execution/README.md`](../execution/README.md).
- Milestone deliverables at a glance: [`06-roadmap-and-milestones.md`](06-roadmap-and-milestones.md).
- Decisions: [`08-architecture-decisions.md`](08-architecture-decisions.md) (ADR-001 to ADR-027).
