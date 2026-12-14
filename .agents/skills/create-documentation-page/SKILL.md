---
name: create-documentation-page
description: 'Use when creating or updating Cohors user documentation (website/content/docs) or internal documentation (docs/).'
argument-hint: 'Documentation topic and source files'
---

# Create documentation page

## Procedure
1. Read `docs/README.md` to find the single home for the topic. User docs go in `website/content/docs/` (English and `.pt-br.md`); internal docs go in `docs/`.
2. Identify source scripts/scenes/resources and public exports, signals, methods, and node ownership.
3. Create or update the smallest directly related page; update indexes only when discoverability changes.
4. Use working Godot 4 examples and absolute repository concepts rather than invented paths or APIs.
5. Link to source and related docs. Validate links and Markdown structure.

## Page checklist
- Purpose and scope
- Architecture position
- Public API or configuration
- Signals and event flow
- Minimal usage example
- Related limitations or WIP status
- No documentation of prototype behaviour outside `prototype-status.md` (ADR-027)
