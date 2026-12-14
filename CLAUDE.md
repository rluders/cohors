# Claude Project Guidance

Use [AGENTS.md](AGENTS.md) as the canonical repository-wide guidance. These Claude-specific additions are intentionally small.

## Default behavior
- Work in the actual Godot architecture: `godot/addons/cohors/core`, `godot/addons/cohors/entities`, and `godot/addons/cohors/features`. The Godot project is `godot/`; Godot paths in plans are relative to it.
- Prefer the catalogued contracts (execution README §6–7) over parallel implementations. Prototype managers, components, and states are replaced by their tasks, not extended.
- Keep addon code reusable; demos are technical feature scenes in `godot/demo/<feature>/`, not a game.
- Before editing, find the task in `docs/planning/execution/` and confirm it is Ready in `SEQUENCE.md`. Replace prototype code instead of shimming it (ADR-027).
- After editing, run the smallest relevant Godot validation available and inspect changed files for accidental generated or import artifacts.

## Trail context
- When Trail is initialized, consult its graft map and shared `.trail/` learnings before large or cross-feature changes.
- Record durable repository decisions as Trail learnings only when they are not better expressed as permanent rules in `AGENTS.md`, scoped instructions, or skill procedures.

## Reusable workflows
- Feature implementation: `.agents/skills/create-feature-slice/SKILL.md`
- Documentation: `.agents/skills/create-documentation-page/SKILL.md`
- Tests: `.agents/skills/create-feature-test/SKILL.md`
- Benchmarks: `.agents/skills/create-benchmark-report/SKILL.md`
- Reviews: `.agents/skills/review-feature-change/SKILL.md`
