---
applyTo: '{README.md,docs/**/*.md,website/content/docs/**/*.md}'
description: 'Documentation conventions for the RTS framework architecture and public API.'
---

# Documentation rules

- Update documentation that describes behavior changed by the implementation.
- User documentation lives in `website/content/docs/` (keep `.pt-br.md` in sync); internal plans and decisions live in `docs/`. `docs/README.md` maps each topic to its one home.
- Match existing headings and terminology. Reuse names for core systems, entities, components, managers, states, and features.
- Link to source files and existing docs instead of copying implementation blocks.
- Document signals, exported properties, and expected node ownership for public APIs. No migration notes before `0.1.0`; delete docs for replaced prototype code (ADR-027).
- Mark work-in-progress or unstable behavior honestly.
- Keep examples executable or clearly scoped to Godot 4 syntax.
- Do not include generated build artifacts, machine paths, secrets, or temporary benchmark logs.
