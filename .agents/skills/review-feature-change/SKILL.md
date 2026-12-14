---
name: review-feature-change
description: 'Use when reviewing an RTS framework feature diff or branch for correctness, task scope, architecture, tests, docs, and performance risks.'
argument-hint: 'Files, branch, feature, or PR to review'
---

# Review feature change

## Procedure
1. Inspect `git diff`, changed public symbols, scenes/resources, and directly related docs.
2. Trace signal flow and node/resource ownership across the changed feature.
3. Check the PR against its task in `docs/planning/execution/M*.md`: scope, dependencies, acceptance criteria, and ADR-027 (replaced prototype code, scenes, and docs are deleted; no shims or legacy flags; demos and `website/content/docs/` updated). Check UID references after moves.
4. Identify correctness, lifecycle, determinism, and performance risks in descending severity.
5. Verify or suggest the smallest relevant tests and Godot validation.

## Output
- Findings first, ordered by severity and confidence
- Include file path and line or symbol
- State impact and a surgical remediation
- Separate explicit findings from assumptions or unexecuted validation
