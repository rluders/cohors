# Cohors — Planning and Engineering Documentation

Internal architecture, decisions, and execution plan for the Cohors monorepo. Published user
documentation lives in `website/content/docs/`; see [`../README.md`](../README.md) for the full
documentation map.

## Read in this order

1. [plan/01-product-vision.md](plan/01-product-vision.md) — what Cohors is and is not.
2. [plan/08-architecture-decisions.md](plan/08-architecture-decisions.md) — ADR-001 to ADR-027. The
   ADRs win over every other planning page.
3. [plan/06-roadmap-and-milestones.md](plan/06-roadmap-and-milestones.md) — milestone deliverables.
4. [execution/SEQUENCE.md](execution/SEQUENCE.md) — **what to work on next, what is blocked, and why.**
5. [execution/README.md](execution/README.md) — task rules, issue template, labels, contract and
   event catalogs.

## Contents

| Path | Role |
|---|---|
| `plan/01`–`05` | Vision, target architecture, navigation/movement, native core/simulation, gameplay and developer experience |
| `plan/06` | Roadmap, same milestone numbering as the execution plan |
| `plan/07` | Repository audit checklist (current state vs. target) |
| `plan/08` | Architecture decisions |
| `plan/09` | Language tiers, editor workflow, modules, 2D/3D |
| `plan/10` | Performance budgets and tier promotion rules |
| `plan/11` | Execution index |
| `plan/12` | v0.2.0 candidates (draft, not accepted): RTS survey, proposed themes, measured performance work |
| `execution/` | One file per milestone; one task = one issue = one PR |
| `templates/issue-refinement.md` | Refinement template, used when an issue becomes Ready |
| `reports/` | Dated audit evidence; a report is a snapshot and is not updated afterwards |

User-facing outputs of the plan: the [tutorials](../../website/content/docs/tutorials/index.mdx), the
[API reference](../../website/content/docs/reference/api/index.mdx), the contract and event catalogs
under [reference/](../../website/content/docs/reference/contracts.mdx), and the
[changelog](../../CHANGELOG.md) (M7-03).

## Keeping SEQUENCE.md in step with GitHub

`tools/planning/check-sequence.sh` reads every task row of the
[execution/SEQUENCE.md](execution/SEQUENCE.md) status tables (§3) and compares its Status column with
the GitHub issue it names (`gh issue view N --json state,stateReason`). It prints each mismatch and
exits 1 if there is one. A mismatch is:

- **Done**, but the issue is open;
- **Blocked** or **Ready**, but the issue is closed as completed;
- **Cancelled**, but the issue is closed as completed;
- the issue is closed as not planned, but the row is not **Cancelled**.

Run it before you update the status snapshot, and fix every row it reports. It needs an authenticated
`gh`, so it runs locally and is not part of CI. `COHORS_REPO` selects another repository (default
`rluders/cohors`). `tools/planning/test-check-sequence.sh` tests it with a fake `gh`.

## Precedence when pages disagree

ADRs (`plan/08`) → task text in `execution/M*.md` → `execution/SEQUENCE.md` → other `plan/` pages →
dated reports. Fix the lower-precedence page in the same PR that finds the conflict.

## Product direction (summary)

A generic RTS framework for Godot 4.8 .NET with three language tiers (GDScript glue, C# gameplay
rules, C++20/GDExtension for the ADR-026 kernels), 2D and 3D from day 0, desktop and consoles only.
5k–10k units is a scale target to be demonstrated by benchmarks, not a guarantee. The current
GDScript addon is a prototype that is replaced, not preserved, until `0.1.0` (ADR-027).
