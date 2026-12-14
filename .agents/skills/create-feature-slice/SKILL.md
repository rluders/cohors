---
name: create-feature-slice
description: 'Use when implementing one execution-plan task (one issue, one PR) that adds or replaces an RTS framework feature across addon code, C#/C++, demo scenes, tests, and published docs.'
argument-hint: 'Task ID (for example M1-08)'
---

# Create feature slice

## Procedure
1. Read the task in `docs/planning/execution/M*.md` and confirm it is **Ready** in `docs/planning/execution/SEQUENCE.md`. Stop if a dependency is not merged.
2. Read the ADRs the task cites (`docs/planning/plan/08-architecture-decisions.md`), especially ADR-009 (batch across tiers), ADR-026 (tiers), and ADR-027 (replace, do not shim).
3. Inspect the prototype code the task replaces under `addons/rts_framework/` and every caller in the addon and `demo/`.
4. Implement in the declared tier and directory (ADR-024): GDScript in `features/<module>/`, C# in `dotnet/<Module>/`, C++ in `native/`.
5. Delete the replaced prototype code, scenes, autoloads, and docs in the same PR. No aliases, legacy flags, or deprecation warnings.
6. Update the feature's demo scenes (`demo/<feature>/`, 2D and 3D) and the matching `website/content/docs/` page.
7. Add tests (and equivalence tests plus a before/after benchmark for a tier port). Run the checks listed in `AGENTS.md`.
8. Update the task's Status in `SEQUENCE.md` and write the PR body per the Definition of Done (execution README §4).

## Checklist
- One observable behaviour; within the size limit (deleted legacy files do not count).
- Contracts and events match the catalog IDs in the execution README.
- No per-entity per-frame cross-tier calls.
- 2D and 3D both covered when the feature is dimension-agnostic.
- No generated, cache, or build files staged.
