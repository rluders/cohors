---
applyTo: '**/*.gd'
description: 'Godot 4 GDScript conventions for the RTS framework addon and demo.'
---

# GDScript rules

- Follow Godot 4 syntax and the repository's tab indentation.
- Prefer typed locals, parameters, return values, and exported properties where they improve API clarity.
- Nothing is public before `0.1.0` (ADR-027): when replacing prototype code, delete it and update callers, demos, and docs in the same change; do not add aliases or deprecation shims.
- Use `@export`, `@onready`, and typed arrays/dictionaries consistently with nearby code.
- Use signals for cross-system communication. Avoid direct references to unrelated managers or nodes.
- Implement lifecycle behavior in the correct callbacks; do not perform expensive work in `_process` unless required and profile it.
- Do not add autoloads; use `EventChannel` resources and entity IDs for cross-module wiring.
- Disconnect dynamically connected signals in `_exit_tree()` or an equivalent ownership method.
- Use `push_warning()`/`push_error()` for actionable misuse; do not spam runtime logs in hot paths.
- Keep classes small and composable. Place shared contracts in `core/`, reusable entities in `entities/`, and domain behavior in `features/<name>/`.
- Preserve `.gd.uid` sidecars when renaming or moving scripts; update scene/resource references with Godot tooling when possible.
